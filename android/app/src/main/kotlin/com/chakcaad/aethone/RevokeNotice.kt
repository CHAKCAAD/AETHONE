package com.chakcaad.aethone

import android.Manifest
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
/// the localized title/body over the engine channel (`showRevokeNotice`);
/// this side only posts it on the VPN service's existing channel.
///
///  * no permission is ever requested here: notifications off / the
///    Android 13+ POST_NOTIFICATIONS grant missing → `notifications-off`,
///    nothing posted;
///  * the tap only OPENS the app: a plain MainActivity intent, never the
///    quick-connect extra, never the service — no connect, no retake, no
///    VpnService.prepare();
///  * it never throws into the channel (the revoke cleanup runs apart).
object RevokeNotice {
    private const val TAG = "AethoneRevokeNotice"

    /// Its own id on the shared channel (1 = the VPN service, 2 = the core
    /// hold service): a later revoke notice replaces an earlier one.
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

    fun post(ctx: Context, title: String, body: String): String = try {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val enabled = Build.VERSION.SDK_INT < 24 || nm.areNotificationsEnabled()
        val granted = Build.VERSION.SDK_INT < 33 ||
            ctx.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        if (!mayPost(enabled, Build.VERSION.SDK_INT, granted)) {
            Log.i(TAG, "revoke notice not shown: notifications are off (not requested)")
            NOTIFICATIONS_OFF
        } else {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                // the same channel (id, name, importance) the VPN service
                // creates — idempotent, no parallel channel
                nm.createNotificationChannel(
                    NotificationChannel(
                        AethoneVpnService.CHANNEL_ID,
                        ctx.getString(R.string.vpn_channel_name),
                        NotificationManager.IMPORTANCE_LOW,
                    ),
                )
            }
            val open = PendingIntent.getActivity(
                ctx,
                NOTIFICATION_ID,
                openAppIntent(ctx),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val n = NotificationCompat.Builder(ctx, AethoneVpnService.CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_aethone)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                .setContentIntent(open)
                .setAutoCancel(true)
                .setOngoing(false)
                .build()
            nm.notify(NOTIFICATION_ID, n)
            POSTED
        }
    } catch (t: Throwable) {
        Log.w(TAG, "revoke notice failed", t)
        FAILED
    }
}
