package com.chakcaad.aethone

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat

/// Phase 1.2 × IAPE — decision 4 (2026-12-15): the ONE Android notification
/// shown when Android revoked AETHONE's VPN while the app is in the
/// background. Dart decides WHEN (one per session, never for a stale event
/// or a user disconnect, in-app instead while in the foreground) and hands
/// over the localized title/body and the channel's localized
/// name/description (`showRevokeNotice`).
///
/// Decision 3 (v2, 2026-12-15): its OWN channel [CHANNEL_ID]
/// (`aethone_vpn_revoke`), created idempotently at [CHANNEL_IMPORTANCE] =
/// IMPORTANCE_DEFAULT — visible, the normal system sound, never HIGH, no
/// heads-up / full-screen intent. The VPN service's `aethone_vpn` channel
/// (IMPORTANCE_LOW) and its foreground notification (id 1) are never
/// touched; the user can tune the revoke channel on its own in Android.
/// Below Android 8 (no channels) the compat priority is PRIORITY_DEFAULT.
///
///  * no permission is ever requested here: notifications off / the
///    Android 13+ POST_NOTIFICATIONS grant missing → `notifications-off`,
///    nothing posted and no channel created;
///  * the tap only OPENS the app: a plain MainActivity intent, never the
///    quick-connect extra, never the service — no connect, no retake, no
///    VpnService.prepare();
///  * one id ([NOTIFICATION_ID]): a later notice replaces an earlier one —
///    never two revoke notices side by side;
///  * it never throws into the channel (the revoke cleanup runs apart).
object RevokeNotice {
    private const val TAG = "AethoneRevokeNotice"

    /// The revoke notice's own channel (decision 3 v2) — never the VPN
    /// service's [AethoneVpnService.CHANNEL_ID].
    const val CHANNEL_ID = "aethone_vpn_revoke"

    /// The channel's INITIAL importance: DEFAULT (visible + normal sound,
    /// no heads-up). Never IMPORTANCE_HIGH. Android keeps the user's own
    /// later choice; re-creating the channel never raises it.
    const val CHANNEL_IMPORTANCE = NotificationManager.IMPORTANCE_DEFAULT

    /// Android < 8 (no channels): the equivalent compat priority.
    const val COMPAT_PRIORITY = NotificationCompat.PRIORITY_DEFAULT

    /// Its own notification id (1 = the VPN service, 2 = the core hold
    /// service): a later revoke notice replaces an earlier one.
    const val NOTIFICATION_ID = 3

    const val POSTED = "posted"
    const val NOTIFICATIONS_OFF = "notifications-off"
    const val FAILED = "failed"

    /// Pure gate (JVM-tested): may a notification be posted at all?
    /// [sdk] ≥ 33 additionally needs the runtime POST_NOTIFICATIONS grant.
    fun mayPost(enabled: Boolean, sdk: Int, postGranted: Boolean): Boolean =
        enabled && (sdk < 33 || postGranted)

    /// The tap target: the launcher activity, nothing else (no extras).
    fun openAppIntent(ctx: Context): Intent =
        Intent(ctx, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)

    /// Creates (or refreshes the localized name/description of) the revoke
    /// channel. Idempotent: Android keeps one channel per id, never raises
    /// an existing channel's importance and keeps the user's settings.
    /// API 26+ only; a no-op below.
    fun ensureChannel(nm: NotificationManager, name: String, description: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val ch = NotificationChannel(CHANNEL_ID, name, CHANNEL_IMPORTANCE)
        ch.description = description
        nm.createNotificationChannel(ch)
    }

    /// The user switched the revoke channel off (API 26+).
    private fun channelBlocked(nm: NotificationManager): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            nm.getNotificationChannel(CHANNEL_ID)?.importance ==
            NotificationManager.IMPORTANCE_NONE

    /// The notice itself: no full-screen intent, not ongoing, auto-cancel.
    fun build(ctx: Context, title: String, body: String): Notification {
        val open = PendingIntent.getActivity(
            ctx,
            NOTIFICATION_ID,
            openAppIntent(ctx),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return NotificationCompat.Builder(ctx, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_aethone)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setContentIntent(open)
            // Android < 8: the channel's DEFAULT importance as a compat
            // priority + the normal sound (no vibration permission needed)
            .setPriority(COMPAT_PRIORITY)
            .setDefaults(NotificationCompat.DEFAULT_SOUND)
            .setOnlyAlertOnce(true)
            .setAutoCancel(true)
            .setOngoing(false)
            .build()
    }

    const val CLEARED = "cleared"
    const val KEPT = "kept"

    /// Revoke lifecycle cleanup (2026-12-16) — pure gate (JVM-tested): may
    /// the stale notice of an EARLIER session be cleared now? Only when a
    /// NEW tunnel session really succeeded: the VPN service is alive, its
    /// engine RUNNING on an installed TUN session (Builder.establish()
    /// returned an interface), and no revoke was seen since (consentLost
    /// latched by onRevoke / a refused establish). Never on a connect
    /// request, Starting / Connecting / waiting for permission, a failed or
    /// cancelled attempt, or a session that was itself revoked.
    fun mayClear(
        serviceAlive: Boolean,
        engineRunning: Boolean,
        tunSession: Boolean,
        consentLost: Boolean,
    ): Boolean = serviceAlive && engineRunning && tunSession && !consentLost

    /// Cancels ONLY the revoke notice ([NOTIFICATION_ID] = 3) — never the
    /// VPN service's foreground notification (id 1) or the core hold's
    /// (id 2) — when [newSessionOwnsVpn] (see [mayClear]). Cancelling needs
    /// no notification permission; with notifications off it is a no-op.
    /// Never throws into the channel.
    fun clearStale(ctx: Context, newSessionOwnsVpn: Boolean): String = try {
        if (!newSessionOwnsVpn) {
            Log.i(TAG, "stale revoke notice kept: no new VPN session owns the tunnel")
            KEPT
        } else {
            val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.cancel(NOTIFICATION_ID)
            Log.i(TAG, "stale revoke notice cleared: a new VPN session is up")
            CLEARED
        }
    } catch (t: Throwable) {
        Log.w(TAG, "clearing the stale revoke notice failed", t)
        FAILED
    }

    fun post(
        ctx: Context,
        title: String,
        body: String,
        channelName: String? = null,
        channelDescription: String? = null,
    ): String = try {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val enabled = Build.VERSION.SDK_INT < 24 || nm.areNotificationsEnabled()
        val granted = Build.VERSION.SDK_INT < 33 ||
            ctx.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        if (!mayPost(enabled, Build.VERSION.SDK_INT, granted)) {
            Log.i(TAG, "revoke notice not shown: notifications are off (not requested)")
            NOTIFICATIONS_OFF
        } else {
            ensureChannel(
                nm,
                channelName?.takeIf { it.isNotBlank() }
                    ?: ctx.getString(R.string.revoke_channel_name),
                channelDescription?.takeIf { it.isNotBlank() }
                    ?: ctx.getString(R.string.revoke_channel_description),
            )
            if (channelBlocked(nm)) {
                // the user turned THIS channel off in Android: respected
                Log.i(TAG, "revoke notice not shown: its channel is off")
                NOTIFICATIONS_OFF
            } else {
                nm.notify(NOTIFICATION_ID, build(ctx, title, body))
                POSTED
            }
        }
    } catch (t: Throwable) {
        Log.w(TAG, "revoke notice failed", t)
        FAILED
    }
}
