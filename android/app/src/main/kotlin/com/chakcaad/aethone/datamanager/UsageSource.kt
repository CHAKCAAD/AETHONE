package com.chakcaad.aethone.datamanager

import android.app.AppOpsManager
import android.app.usage.NetworkStats
import android.app.usage.NetworkStatsManager
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.os.Build
import android.os.Process
import android.util.Log

/// Smart Data Manager — the PRIMARY usage source: Android's own
/// NetworkStatsManager (the numbers behind Settings › Data usage).
///
/// Why it is primary (docs/data-manager.md §2):
///  * per UID AND per network type (TYPE_MOBILE / TYPE_WIFI, roaming flag
///    per bucket) — Wi-Fi vs mobile comes from the interface the bytes
///    really used, never from the TUN, so a network switch cannot double
///    count;
///  * it covers traffic while the VPN is off, apps excluded from the tunnel
///    and UDP / IPv6 — everything the tunnel meter cannot see;
///  * with a VPN up, Android re-attributes the VPN's underlying traffic to
///    the apps that sent it (NetworkStatsService «migrateTun», Android 7+),
///    so an app's mobile/Wi-Fi bytes include its tunnelled traffic (plus its
///    share of tunnel overhead) and Aethone's own uid keeps only the rest.
///    The TUN interface itself is not TYPE_MOBILE/TYPE_WIFI, so it is never
///    added on top.
///
/// Needs Usage Access (PACKAGE_USAGE_STATS app-op, granted by the user in
/// system settings). Without it every call here answers null and the
/// Data Manager falls back to the tunnel meter for «any network» rules.
/// Buckets are ~2 h for UID data; a window edge inside a bucket is
/// pro-rated by the platform. Freshness depends on the platform poll
/// (poll-on-open is requested; OEMs may rate-limit it).
object UsageSource {
    private const val TAG = "AethoneDM"

    /// Phase 2 instrumentation: NetworkStatsManager binder queries issued
    /// by the Data Manager since process start (battery tests, perf report).
    val queryCount = java.util.concurrent.atomic.AtomicLong()

    /// Coalescing: a pass from the UI, an edit and the loop can land within
    /// moments of each other and ask for the SAME windows; NetworkStats
    /// cannot be fresher than its own poll, so an answer younger than
    /// [CACHE_MS] is reused instead of queried again.
    private const val CACHE_MS = 5_000L
    private val cache = java.util.concurrent.ConcurrentHashMap<String, Pair<Long, Any>>()

    @Suppress("UNCHECKED_CAST")
    private fun <T : Any> cached(key: String, load: () -> T?): T? {
        val now = android.os.SystemClock.elapsedRealtime()
        cache[key]?.let { (t, v) -> if (now - t in 0 until CACHE_MS) return v as T }
        val v = load() ?: return null
        if (cache.size > 32) cache.clear()
        cache[key] = now to v
        return v
    }

    /// Drops coalesced answers (Usage Access changed, tests).
    fun invalidate() = cache.clear()

    class NetBytes {
        var mobileRx = 0L; var mobileTx = 0L
        var roamRx = 0L; var roamTx = 0L
        var wifiRx = 0L; var wifiTx = 0L

        fun up(net: NetScope): Long = when (net) {
            NetScope.ANY -> mobileTx + wifiTx
            NetScope.MOBILE -> mobileTx
            NetScope.ROAMING -> roamTx
            NetScope.WIFI -> wifiTx
        }

        fun down(net: NetScope): Long = when (net) {
            NetScope.ANY -> mobileRx + wifiRx
            NetScope.MOBILE -> mobileRx
            NetScope.ROAMING -> roamRx
            NetScope.WIFI -> wifiRx
        }

        fun add(o: NetBytes) {
            mobileRx += o.mobileRx; mobileTx += o.mobileTx; roamRx += o.roamRx; roamTx += o.roamTx
            wifiRx += o.wifiRx; wifiTx += o.wifiTx
        }
    }

    fun hasUsageAccess(context: Context): Boolean = try {
        val ops = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
        } else {
            @Suppress("DEPRECATION")
            ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
        }
        if (mode == AppOpsManager.MODE_DEFAULT) {
            context.checkCallingOrSelfPermission(android.Manifest.permission.PACKAGE_USAGE_STATS) == PackageManager.PERMISSION_GRANTED
        } else {
            mode == AppOpsManager.MODE_ALLOWED
        }
    } catch (t: Throwable) {
        false
    }

    /// Android 13+ blocks Usage Access (and other «restricted settings») for
    /// apps installed outside an app store until the user taps ⋮ › «Allow
    /// restricted settings» on the app's info page. Read from the
    /// ACCESS_RESTRICTED_SETTINGS app-op (MODE_ERRORED / IGNORED = still
    /// restricted). Any failure reads as "not restricted" (the normal
    /// Usage Access screen is then offered, as before).
    fun restrictedSettings(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < 33) return false
        return try {
            val ops = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
            val mode = ops.unsafeCheckOpNoThrow("android:access_restricted_settings", Process.myUid(), context.packageName)
            mode == AppOpsManager.MODE_ERRORED || mode == AppOpsManager.MODE_IGNORED
        } catch (_: Throwable) {
            false
        }
    }

    private fun nsm(context: Context): NetworkStatsManager? =
        context.getSystemService(Context.NETWORK_STATS_SERVICE) as? NetworkStatsManager

    /// Per-uid bytes in [w] on mobile (with roaming split) and Wi-Fi; null
    /// when Usage Access is missing or the platform refused. Raw uids
    /// (user id included); UID_REMOVED / UID_TETHERING keep their own keys.
    fun perUid(context: Context, w: Window): Map<Int, NetBytes>? {
        if (!hasUsageAccess(context)) return null
        return cached("uid|${w.start}|${w.end}") { perUidQuery(context, w) }
    }

    private fun perUidQuery(context: Context, w: Window): Map<Int, NetBytes>? {
        val m = nsm(context) ?: return null
        val out = HashMap<Int, NetBytes>()
        return try {
            for (type in intArrayOf(ConnectivityManager.TYPE_MOBILE, ConnectivityManager.TYPE_WIFI)) {
                queryCount.incrementAndGet()
                @Suppress("DEPRECATION")
                val stats = m.querySummary(type, null, w.start, w.end)
                stats.use { s ->
                    val b = NetworkStats.Bucket()
                    while (s.hasNextBucket()) {
                        s.getNextBucket(b)
                        val nb = out.getOrPut(b.uid) { NetBytes() }
                        if (type == ConnectivityManager.TYPE_WIFI) {
                            nb.wifiRx += b.rxBytes; nb.wifiTx += b.txBytes
                        } else {
                            nb.mobileRx += b.rxBytes; nb.mobileTx += b.txBytes
                            if (b.roaming == NetworkStats.Bucket.ROAMING_YES) { nb.roamRx += b.rxBytes; nb.roamTx += b.txBytes }
                        }
                    }
                }
            }
            out
        } catch (t: Throwable) {
            Log.w(TAG, "netstats per-uid query failed", t)
            null
        }
    }

    /// Whole-device bytes in [w] (every uid, tethering included); the
    /// single source of the global budgets. null without access.
    fun device(context: Context, w: Window): NetBytes? {
        if (!hasUsageAccess(context)) return null
        return cached("dev|${w.start}|${w.end}") { deviceQuery(context, w) }
    }

    private fun deviceQuery(context: Context, w: Window): NetBytes? {
        val m = nsm(context) ?: return null
        return try {
            val nb = NetBytes()
            queryCount.addAndGet(2)
            @Suppress("DEPRECATION")
            m.querySummaryForDevice(ConnectivityManager.TYPE_MOBILE, null, w.start, w.end).let { nb.mobileRx = it.rxBytes; nb.mobileTx = it.txBytes }
            @Suppress("DEPRECATION")
            m.querySummaryForDevice(ConnectivityManager.TYPE_WIFI, null, w.start, w.end).let { nb.wifiRx = it.rxBytes; nb.wifiTx = it.txBytes }
            nb
        } catch (t: Throwable) {
            Log.w(TAG, "netstats device query failed", t)
            null
        }
    }

    /// One uid's history in [w], folded into [bucketMs] buckets on the
    /// local clock (bucket start -> NetBytes). For the App Details charts.
    fun uidSeries(context: Context, uid: Int, w: Window, bucketMs: Long, tzOffset: (Long) -> Long): Map<Long, NetBytes>? {
        if (!hasUsageAccess(context)) return null
        val m = nsm(context) ?: return null
        val out = HashMap<Long, NetBytes>()
        return try {
            for (type in intArrayOf(ConnectivityManager.TYPE_MOBILE, ConnectivityManager.TYPE_WIFI)) {
                queryCount.incrementAndGet()
                @Suppress("DEPRECATION")
                val stats = m.queryDetailsForUid(type, null, w.start, w.end, uid)
                stats.use { s ->
                    val b = NetworkStats.Bucket()
                    while (s.hasNextBucket()) {
                        s.getNextBucket(b)
                        val mid = (b.startTimeStamp + b.endTimeStamp) / 2
                        val off = tzOffset(mid)
                        val k = ((mid + off) / bucketMs) * bucketMs - off
                        val nb = out.getOrPut(k) { NetBytes() }
                        if (type == ConnectivityManager.TYPE_WIFI) {
                            nb.wifiRx += b.rxBytes; nb.wifiTx += b.txBytes
                        } else {
                            nb.mobileRx += b.rxBytes; nb.mobileTx += b.txBytes
                            if (b.roaming == NetworkStats.Bucket.ROAMING_YES) { nb.roamRx += b.rxBytes; nb.roamTx += b.txBytes }
                        }
                    }
                }
            }
            out
        } catch (t: Throwable) {
            Log.w(TAG, "netstats uid series failed", t)
            null
        }
    }
}
