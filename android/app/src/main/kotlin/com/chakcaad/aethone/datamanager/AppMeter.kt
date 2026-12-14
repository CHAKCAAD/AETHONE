package com.chakcaad.aethone.datamanager

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.TimeZone
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/// Smart Data Manager — Aethone's OWN per-app, per-network counter, fed by
/// the tunnel's per-flow meter (dev.zeptun.Zeptun.meter, the same payload
/// deltas Traffic Analytics uses) and tagged with the network that is
/// current when the bytes move (QuotaGuard's default-network callback).
///
/// Why it exists (owner round 2, docs/data-manager.md §15):
///  1. **Per-network limits without Usage Access.** Android gives per-app
///     Mobile / Wi-Fi numbers only through Usage Access, which side-loaded
///     installs often cannot grant. This meter gives them for every app in
///     the tunnel, with no permission.
///  2. **Alerts on time, without polling.** NetworkStats has no push and
///     lags behind (platform poll). Each meter delta is checked against the
///     bytes left to the app's next alert / block ([arm]); the moment an app
///     crosses, ONE evaluation is requested. Nothing runs while no app moves
///     data, and a moving app costs one map lookup per meter report (the
///     engine reports anyway).
///
/// Honest limits: in-tunnel TCP payload only (the zeptun meter has no UDP
/// hook), so the number is a LOWER BOUND («at least»); with Usage Access
/// NetworkStats stays the primary source and this meter only fills its lag.
/// Stored: per local day × uid × network, in one small SharedPreferences
/// JSON (written at most once per evaluation / tunnel stop), 62 days.
object AppMeter {
    private const val PREFS = "aethone_dm_app_meter"
    private const val KEY = "v1"
    private const val KEEP_DAYS = 62
    private const val MAX_FLOWS = 8192

    /// Network index: 0 = mobile (not roaming), 1 = roaming, 2 = Wi-Fi.
    private const val N_MOBILE = 0
    private const val N_ROAM = 1
    private const val N_WIFI = 2

    @Volatile var active = false
        private set
    private val flows = ConcurrentHashMap<String, Int>()
    private val lock = Any()

    /// day start → uid → [mobileRx, mobileTx, roamRx, roamTx, wifiRx, wifiTx]
    private val days = HashMap<Long, HashMap<Int, LongArray>>()
    private var loaded = false
    private var dirty = false

    /// Bytes per uid since the last evaluation armed the triggers
    /// (index = network, as above).
    private val sinceArm = ConcurrentHashMap<Int, LongArray>()

    /// uid → the triggers of its rules: (scope, bytes left to the next
    /// alert / the limit).
    @Volatile private var triggers: Map<Int, List<Pair<NetScope, Long>>> = emptyMap()
    private val fired = AtomicBoolean(false)
    @Volatile private var onTrigger: (() -> Unit)? = null

    /// Unit-test seams.
    @Volatile internal var netForTest: (() -> NetScope?)? = null
    @Volatile internal var nowForTest: (() -> Long)? = null
    private fun now() = nowForTest?.invoke() ?: System.currentTimeMillis()

    fun key(proto: Int, src: ByteArray, sport: Int, dst: ByteArray, dport: Int): String {
        val sb = StringBuilder(48).append(proto).append('|')
        for (b in src) sb.append(b.toInt() and 0xff).append('.')
        sb.append(':').append(sport).append('>')
        for (b in dst) sb.append(b.toInt() and 0xff).append('.')
        return sb.append(':').append(dport).toString()
    }

    /// Tunnel up with at least one enabled rule (QuotaGuard decides).
    fun start(onTrigger: () -> Unit) {
        this.onTrigger = onTrigger
        flows.clear()
        active = true
    }

    fun stop(context: Context?) {
        active = false
        flows.clear()
        onTrigger = null
        context?.let { runCatching { flush(it) } }
    }

    /// HybridRouter.route (engine thread): the owner of a new flow.
    fun onFlowOpen(proto: Int, src: ByteArray, sport: Int, dst: ByteArray, dport: Int, uid: Int?) {
        // TCP only: the zeptun meter reports TCP flows (no UDP hook)
        if (!active || proto != 6 || uid == null || uid < 0) return
        if (flows.size >= MAX_FLOWS) flows.clear() // bounded; a lost owner = an uncounted flow, never a wrong one
        flows[key(proto, src, sport, dst, dport)] = uid
    }

    /// Zeptun.meter (engine thread): payload deltas of one flow.
    fun onMeter(proto: Int, src: ByteArray, sport: Int, dst: ByteArray, dport: Int, up: Long, down: Long, closed: Boolean) {
        if (!active) return
        val k = key(proto, src, sport, dst, dport)
        val uid = (if (closed) flows.remove(k) else flows[k]) ?: return
        if (up <= 0 && down <= 0) return
        add(uid, netNow(), down.coerceAtLeast(0), up.coerceAtLeast(0), now(), TimeZone.getDefault())
    }

    private fun netNow(): NetScope? = netForTest?.invoke() ?: QuotaGuard.currentNet

    private fun idx(net: NetScope?): Int = when (net) {
        NetScope.WIFI -> N_WIFI
        NetScope.ROAMING -> N_ROAM
        // unknown (between networks) is booked as mobile: the costly side,
        // so a mobile limit is never under-counted
        else -> N_MOBILE
    }

    internal fun add(uid: Int, net: NetScope?, rx: Long, tx: Long, now: Long, tz: TimeZone) {
        val n = idx(net)
        synchronized(lock) {
            val day = Periods.day(now, tz).start
            val row = days.getOrPut(day) { HashMap() }.getOrPut(uid) { LongArray(6) }
            row[n * 2] += rx
            row[n * 2 + 1] += tx
            dirty = true
        }
        val s = sinceArm.getOrPut(uid) { LongArray(3) }
        synchronized(s) { s[n] += rx + tx }
        checkTrigger(uid, s)
    }

    private fun bytesIn(s: LongArray, scope: NetScope): Long = synchronized(s) {
        when (scope) {
            NetScope.ANY -> s[0] + s[1] + s[2]
            NetScope.MOBILE -> s[0] + s[1] // mobile includes roaming
            NetScope.ROAMING -> s[1]
            NetScope.WIFI -> s[2]
        }
    }

    private fun checkTrigger(uid: Int, s: LongArray) {
        val t = triggers[uid] ?: return
        if (t.any { (scope, left) -> bytesIn(s, scope) >= left } && fired.compareAndSet(false, true)) {
            onTrigger?.invoke()
        }
    }

    /// Start of an evaluation: the bytes each uid moved since the previous
    /// one ([mobile, roaming, wifi]), and a fresh count from now on.
    fun takeSince(): Map<Int, LongArray> {
        val out = HashMap<Int, LongArray>()
        for (uid in sinceArm.keys.toList()) {
            val s = sinceArm.remove(uid) ?: continue
            out[uid] = synchronized(s) { s.copyOf() }
        }
        return out
    }

    fun since(s: LongArray?, scope: NetScope): Long = if (s == null) 0L else bytesIn(s, scope)

    /// End of an evaluation: what each app may still move before something
    /// must happen (its next alert threshold, or its limit).
    fun arm(next: Map<Int, List<Pair<NetScope, Long>>>) {
        triggers = next
        fired.set(false)
        // bytes that arrived during the pass may already cross
        for ((uid, s) in sinceArm) checkTrigger(uid, s)
    }

    /// Smallest bytes-left of any armed trigger (the loop's counter gate).
    fun headroom(): Long? = triggers.values.flatten().minOfOrNull { it.second }

    /// Bytes [rx, tx] of [uid] on [scope] in the local days of [w].
    fun usage(context: Context, uid: Int, scope: NetScope, w: Window): LongArray {
        synchronized(lock) {
            load(context)
            var rx = 0L
            var tx = 0L
            for ((day, m) in days) {
                if (day < w.start || day >= w.end) continue
                val r = m[uid] ?: continue
                val pairs = when (scope) {
                    NetScope.ANY -> intArrayOf(N_MOBILE, N_ROAM, N_WIFI)
                    NetScope.MOBILE -> intArrayOf(N_MOBILE, N_ROAM)
                    NetScope.ROAMING -> intArrayOf(N_ROAM)
                    NetScope.WIFI -> intArrayOf(N_WIFI)
                }
                for (n in pairs) { rx += r[n * 2]; tx += r[n * 2 + 1] }
            }
            return longArrayOf(rx, tx)
        }
    }

    /// Per-day per-network series of one uid (the app chart without Usage
    /// Access): day → [mobileRx, mobileTx, roamRx, roamTx, wifiRx, wifiTx].
    fun series(context: Context, uid: Int, from: Long, to: Long): Map<Long, LongArray> = synchronized(lock) {
        load(context)
        days.filterKeys { it in from until to }.mapNotNull { (d, m) -> m[uid]?.let { d to it.copyOf() } }.toMap()
    }

    private fun load(context: Context) {
        if (loaded) return
        loaded = true
        val raw = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null) ?: return
        try {
            val o = JSONObject(raw)
            for (d in o.keys()) {
                val day = d.toLongOrNull() ?: continue
                val m = o.optJSONObject(d) ?: continue
                val map = days.getOrPut(day) { HashMap() }
                for (u in m.keys()) {
                    val uid = u.toIntOrNull() ?: continue
                    val a = m.optJSONArray(u) ?: continue
                    val row = map.getOrPut(uid) { LongArray(6) }
                    for (i in 0 until minOf(6, a.length())) row[i] += a.optLong(i)
                }
            }
        } catch (_: Throwable) {
            // a damaged file only loses this meter's history
        }
    }

    /// Writes the day table (called per evaluation and at tunnel stop).
    fun flush(context: Context) {
        synchronized(lock) {
            load(context)
            if (!dirty) return
            val cut = Periods.day(now(), TimeZone.getDefault()).start - KEEP_DAYS * 86_400_000L
            days.keys.filter { it < cut }.forEach { days.remove(it) }
            val o = JSONObject()
            for ((d, m) in days) {
                val mo = JSONObject()
                for ((uid, r) in m) mo.put(uid.toString(), JSONArray().apply { r.forEach { put(it) } })
                o.put(d.toString(), mo)
            }
            context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, o.toString()).apply()
            dirty = false
        }
    }

    internal fun resetForTest() {
        synchronized(lock) { days.clear(); loaded = true; dirty = false }
        sinceArm.clear(); triggers = emptyMap(); fired.set(false); flows.clear()
    }
}
