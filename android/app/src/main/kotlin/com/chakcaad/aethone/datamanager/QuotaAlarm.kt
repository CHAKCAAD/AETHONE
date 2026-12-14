package com.chakcaad.aethone.datamanager

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.util.Log

/// Smart Data Manager — alerts while the tunnel is OFF (the tunnel loop in
/// [QuotaGuard] covers the time it is on). One INEXACT, NON-WAKEUP alarm
/// every 30 min (ELAPSED_REALTIME: it never wakes the phone; it fires with
/// the next wake-up the system batches), armed only while at least one
/// enabled rule or budget exists. No foreground/background service, no
/// WorkManager dependency. Re-armed after reboot / app update by
/// [QuotaAlarmReceiver] (RECEIVE_BOOT_COMPLETED).
object QuotaAlarm {
    const val ACTION = "com.chakcaad.aethone.DM_CHECK"
    private const val INTERVAL_MS = 30 * 60_000L

    private fun pending(ctx: Context, create: Boolean): PendingIntent? {
        val i = Intent(ctx, QuotaAlarmReceiver::class.java).setAction(ACTION)
        val flags = PendingIntent.FLAG_IMMUTABLE or (if (create) PendingIntent.FLAG_UPDATE_CURRENT else PendingIntent.FLAG_NO_CREATE)
        return PendingIntent.getBroadcast(ctx, 7301, i, flags)
    }

    /// Arms or cancels the alarm to match the current configuration.
    fun sync(context: Context) {
        val ctx = context.applicationContext
        val am = ctx.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val cfg = try { ConfigStore.get(ctx).read() } catch (_: Throwable) { return }
        val wanted = cfg.rules.any { it.enabled } || cfg.budgets.any { it.enabled }
        try {
            if (wanted) {
                am.setInexactRepeating(
                    AlarmManager.ELAPSED_REALTIME,
                    SystemClock.elapsedRealtime() + INTERVAL_MS,
                    INTERVAL_MS,
                    pending(ctx, true)!!,
                )
            } else {
                pending(ctx, false)?.let { am.cancel(it); it.cancel() }
            }
        } catch (t: Throwable) {
            Log.w("AethoneDM", "alarm sync failed", t)
        }
    }
}

class QuotaAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val ctx = context.applicationContext
        when (intent?.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> {
                QuotaAlarm.sync(ctx)
                return
            }
            QuotaAlarm.ACTION -> Unit
            else -> return
        }
        // The in-tunnel loop already evaluates (and more often): a second
        // pass here would only repeat its NetworkStats queries.
        if (QuotaGuard.loopActive && System.currentTimeMillis() - QuotaGuard.lastEvalAt < 10 * 60_000L) return
        val done = goAsync()
        Thread({
            try {
                QuotaGuard.evaluate(ctx, "alarm")
            } catch (t: Throwable) {
                Log.w("AethoneDM", "alarm evaluation failed", t)
            } finally {
                done.finish()
            }
        }, "aethone-dm-alarm").apply { priority = Thread.MIN_PRIORITY }.start()
    }
}
