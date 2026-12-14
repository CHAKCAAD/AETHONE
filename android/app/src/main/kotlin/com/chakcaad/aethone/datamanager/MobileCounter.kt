package com.chakcaad.aethone.datamanager

import android.content.Context
import android.net.TrafficStats
import android.os.SystemClock
import org.json.JSONObject
import java.util.TimeZone

/// Smart Data Manager — the PERMISSION-FREE source of the whole-phone
/// mobile-data total, so the «monthly mobile internet plan» works without
/// Usage Access (which Android 13+ hides behind «Allow restricted settings»
/// for side-loaded apps — a step most users cannot find).
///
/// [TrafficStats.getMobileRxBytes] / [TrafficStats.getMobileTxBytes] count
/// every byte of the cellular interfaces since boot, for every app, with no
/// permission. The TUN is not a mobile interface, so tunnelled traffic is
/// counted once (as the encrypted bytes that really left on mobile).
///
/// The counters reset at boot, so each [sample] adds the DELTA since the
/// previous sample to the local day it happens in (a reboot is detected
/// from the boot time; the bytes since boot are then the delta). Samples
/// happen on every Data Manager evaluation (UI, edits, the tunnel loop and
/// the 30-min alarm), so a day boundary or a reboot costs at most one
/// sampling interval of attribution, never a double count.
///
/// Stored: one small JSON document in SharedPreferences (per-day totals of
/// the last [KEEP_DAYS] days + the last raw sample). No service, no wakeup.
object MobileCounter {
    private const val PREFS = "aethone_dm_mobile_counter"
    private const val KEY = "v1"
    private const val KEEP_DAYS = 70
    private val lock = Any()

    /// Unit-test seams.
    @Volatile internal var readForTest: (() -> LongArray?)? = null
    @Volatile internal var bootForTest: (() -> Long)? = null

    /// [rx, tx] of the mobile interfaces since boot, or null when the
    /// platform does not support the counters.
    private fun read(): LongArray? {
        readForTest?.let { return it() }
        val rx = TrafficStats.getMobileRxBytes()
        val tx = TrafficStats.getMobileTxBytes()
        if (rx == TrafficStats.UNSUPPORTED.toLong() || tx == TrafficStats.UNSUPPORTED.toLong()) return null
        return longArrayOf(rx.coerceAtLeast(0), tx.coerceAtLeast(0))
    }

    private fun bootTime(now: Long): Long = bootForTest?.invoke() ?: (now - SystemClock.elapsedRealtime())

    fun supported(): Boolean = read() != null

    /// Adds the bytes since the previous sample to today. Cheap (two
    /// in-process counter reads + one small prefs write when bytes moved).
    fun sample(context: Context, now: Long = System.currentTimeMillis(), tz: TimeZone = TimeZone.getDefault()) {
        val cur = read() ?: return
        synchronized(lock) {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val doc = try { JSONObject(prefs.getString(KEY, "{}") ?: "{}") } catch (_: Throwable) { JSONObject() }
            val boot = bootTime(now)
            val lastBoot = doc.optLong("boot", 0L)
            val lastRx = doc.optLong("rx", -1L)
            val lastTx = doc.optLong("tx", -1L)
            // same boot (boot time stable within a minute) and the counter
            // did not go backwards: the delta; otherwise everything since boot
            val sameBoot = lastRx >= 0 && kotlin.math.abs(boot - lastBoot) < 60_000L
            val dRx = if (sameBoot && cur[0] >= lastRx) cur[0] - lastRx else if (lastRx < 0) 0L else cur[0]
            val dTx = if (sameBoot && cur[1] >= lastTx) cur[1] - lastTx else if (lastTx < 0) 0L else cur[1]
            val days = doc.optJSONObject("days") ?: JSONObject()
            if (dRx > 0 || dTx > 0) {
                val day = Periods.day(now, tz).start.toString()
                val d = days.optJSONArray(day)
                val rx = (d?.optLong(0) ?: 0L) + dRx
                val tx = (d?.optLong(1) ?: 0L) + dTx
                days.put(day, org.json.JSONArray().put(rx).put(tx))
                // prune old days
                val cut = now - KEEP_DAYS * 86_400_000L
                val old = days.keys().asSequence().toList().filter { (it.toLongOrNull() ?: 0L) < cut }
                old.forEach { days.remove(it) }
            }
            doc.put("boot", boot).put("rx", cur[0]).put("tx", cur[1]).put("days", days)
            if (!doc.has("since")) doc.put("since", now)
            prefs.edit().putString(KEY, doc.toString()).apply()
        }
    }

    /// Mobile bytes [rx, tx] of the local days whose start lies in [w]
    /// (budget windows are day-aligned), or null when nothing was ever
    /// sampled / the counters are unsupported.
    fun usage(context: Context, w: Window): LongArray? {
        if (read() == null) return null
        val doc = try {
            JSONObject(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null) ?: return null)
        } catch (_: Throwable) {
            return null
        }
        val days = doc.optJSONObject("days") ?: return longArrayOf(0, 0)
        var rx = 0L
        var tx = 0L
        for (k in days.keys()) {
            val t = k.toLongOrNull() ?: continue
            if (t >= w.start && t < w.end) {
                val a = days.optJSONArray(k) ?: continue
                rx += a.optLong(0)
                tx += a.optLong(1)
            }
        }
        return longArrayOf(rx, tx)
    }

    /// When counting began (the first sample), or null.
    fun since(context: Context): Long? = try {
        val s = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null)
        s?.let { JSONObject(it).optLong("since", 0L).takeIf { v -> v > 0 } }
    } catch (_: Throwable) {
        null
    }
}
