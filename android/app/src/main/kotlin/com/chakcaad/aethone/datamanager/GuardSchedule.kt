package com.chakcaad.aethone.datamanager

import java.util.Calendar
import java.util.TimeZone

/// Smart Data Manager — WHEN the runtime evaluates (pure JVM; phase 2
/// battery audit, docs/data-manager.md §8). Every rule below has a stated
/// technical reason; nothing polls «just in case».
///
///  * Event-driven first: a rule / budget / Data Saver edit, a grant, a
///    network change and the UI opening each run one evaluation at once.
///  * Exact edges: the next instant the answer can change by the clock
///    alone (window reset, grant / pause / custom-period end, a Data Saver
///    schedule edge) is computed ([nextBoundary]) and the loop wakes there —
///    a reset is not «up to 60 s / 5 min late» any more, and BlockSet stops
///    blocking at that instant even if the wake is late.
///  * Polling remains ONLY where Android offers no event: per-app usage
///    (NetworkStatsManager has no per-uid push). It runs only while a tunnel
///    is up AND an enabled rule exists; without a tunnel the 30-min inexact,
///    non-wakeup alarm (QuotaAlarm) is the only check.
///  * The poll is GATED ([needsFullEvaluation]): before any NetworkStats
///    binder query the loop reads the tunnel's own byte counter (an
///    in-process read). If the tunnel moved less than a quarter of the
///    smallest remaining headroom of an enforceable Block rule since the last
///    full pass, no such rule can have crossed its limit (a blockable app's
///    traffic all crosses the tunnel; ×4 margin for header / tunnel overhead
///    that NetworkStats counts and the TUN counter does not), so the query is
///    skipped. An idle tunnel therefore costs one counter read per tick and
///    zero NetworkStats queries. A full pass still runs at least every
///    [MAX_STALE_MS] for rules the tunnel cannot see (apps outside it).
object GuardSchedule {
    /// Block rule >= 90 % (or 15 s before a projected crossing): the block
    /// latency the user feels.
    const val FAST_MS = 15_000L
    const val NORMAL_MS = 60_000L
    /// Screen off, armed, not near a limit.
    const val SCREEN_OFF_MS = 300_000L
    /// Tunnel up, only Notify / Guide rules. Owner round 2: an alert that
    /// comes 15 min late is useless (20 MB limit, 30 MB used before the
    /// alert), so Notify rules get the gated loop too; the base is slower
    /// than Block and [adaptiveDelay] pulls it in while data moves fast.
    const val NOTIFY_ONLY_MS = 120_000L
    /// The fastest the loop ticks (heavy traffic close to a limit). A tick
    /// is one in-process counter read; no binder call.
    const val MIN_TICK_MS = 3_000L
    /// The longest the loop trusts the counter gate without a full pass.
    const val MAX_STALE_MS = 900_000L
    /// A boundary wake lands this long after the edge (Calendar rounding).
    const val EDGE_SLACK_MS = 500L

    /// Base loop delay, or null = no loop at all (nothing to watch).
    fun cadence(tunnelUp: Boolean, anyEnabled: Boolean, armed: Boolean, nearLimit: Boolean, interactive: Boolean): Long? = when {
        !tunnelUp || !anyEnabled -> null
        !armed -> NOTIFY_ONLY_MS
        nearLimit -> FAST_MS
        interactive -> NORMAL_MS
        else -> SCREEN_OFF_MS
    }

    /// The delay to the next loop tick: the cadence, pulled in to the next
    /// clock boundary when that comes first.
    fun nextDelay(base: Long?, boundary: Long?, now: Long): Long? {
        val b = boundary?.let { (it - now + EDGE_SLACK_MS).coerceAtLeast(0) }
        return when {
            base == null -> b
            b == null -> base
            else -> minOf(base, b)
        }
    }

    /// Gate of a periodic tick. [tunnelDelta] = bytes the tunnel moved since
    /// the last full pass (null = counter unreadable → never skip);
    /// [headroom] = smallest (limit − used) of an enforceable Block rule
    /// that is not over yet (null = none → only the staleness bound counts).
    fun needsFullEvaluation(tunnelDelta: Long?, headroom: Long?, sinceFullMs: Long, armed: Boolean): Boolean {
        if (sinceFullMs >= MAX_STALE_MS || sinceFullMs < 0) return true
        if (tunnelDelta == null || tunnelDelta < 0) return true
        // owner round 2: the headroom now covers Notify rules' next alert
        // too, so the gate applies whether or not a Block rule is armed
        if (headroom == null) return false
        return tunnelDelta * 4 >= headroom
    }

    /// Owner round 2 — the base cadence pulled in so the tunnel cannot move
    /// more than a quarter of what is [left] (bytes to the nearest alert /
    /// limit, after the bytes already moved) between two ticks at the
    /// current [rateBytesPerMs]; never faster than [MIN_TICK_MS], never
    /// slower than [base]. Idle tunnel / nothing to watch = [base].
    fun adaptiveDelay(base: Long?, left: Long?, rateBytesPerMs: Double?): Long? {
        if (base == null) return null
        if (left == null || rateBytesPerMs == null || rateBytesPerMs <= 0.0) return base
        val t = (left / 4.0 / rateBytesPerMs).toLong()
        return t.coerceIn(MIN_TICK_MS, base)
    }

    /// The next instant after [now] at which an evaluation could answer
    /// differently by the clock alone, or null when none is known.
    fun nextBoundary(
        rules: List<QuotaRule>,
        budgets: List<Budget>,
        grants: List<Grant>,
        saver: DataSaver.Settings,
        now: Long,
        tz: TimeZone,
    ): Long? {
        var best = Long.MAX_VALUE
        fun cand(t: Long) { if (t > now && t < best) best = t }
        for (r in rules) {
            if (!r.enabled) continue
            cand(Periods.window(r, now, tz).end)
            if (r.pausedUntil > now) cand(r.pausedUntil)
            if (r.period == PeriodKind.CUSTOM) { cand(r.customFrom); cand(r.customTo) }
        }
        for (b in budgets) if (b.enabled) cand(Periods.cycle(now, b.startDay, tz).end)
        for (g in grants) cand(g.until)
        for (s in saver.schedules) if (s.enabled) scheduleEdge(s, now, tz)?.let { cand(it) }
        return if (best == Long.MAX_VALUE) null else best
    }

    /// Next start or end (minute precision) of a Data Saver schedule.
    fun scheduleEdge(s: DataSaver.Schedule, now: Long, tz: TimeZone): Long? {
        if (s.days and 0x7f == 0) return null
        var best = Long.MAX_VALUE
        val base = Calendar.getInstance(tz).apply {
            timeInMillis = now
            set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }
        // today and the next 7 days cover every weekday pattern
        for (d in 0..8) {
            for (min in intArrayOf(s.fromMin, s.toMin)) {
                val c = (base.clone() as Calendar).apply {
                    val m = min.coerceIn(0, 1440)
                    add(Calendar.DAY_OF_MONTH, d + m / 1440)
                    set(Calendar.HOUR_OF_DAY, (m % 1440) / 60)
                    set(Calendar.MINUTE, m % 60)
                }
                val t = c.timeInMillis
                if (t > now && t < best) best = t
            }
        }
        return if (best == Long.MAX_VALUE) null else best
    }
}
