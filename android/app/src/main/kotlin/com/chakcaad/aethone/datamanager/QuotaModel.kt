package com.chakcaad.aethone.datamanager

import java.util.Calendar
import java.util.TimeZone

/// Smart Data Manager — the pure model (docs/data-manager.md). No Android
/// API in this file: every rule, period and byte calculation is unit-tested
/// on the JVM (src/test/kotlin/.../datamanager).
///
/// BYTE BASIS (one basis everywhere, the same as Traffic Analytics'
/// formatBytes): 1 KB = 1 024 B, 1 MB = 1 048 576 B, 1 GB = 1 073 741 824 B.
/// Rules persist RAW BYTES (Long); the basis only matters for input/display.
object Bytes {
    const val KB = 1_024L
    const val MB = 1_048_576L
    const val GB = 1_073_741_824L

    /// Exact conversion of a user value in MB / GB to bytes (no float drift:
    /// the value is taken as thousandths). Negative / overflow -> -1.
    fun of(value: Double, unit: String): Long {
        if (value.isNaN() || value < 0) return -1
        val mult = when (unit.uppercase()) { "B" -> 1L; "KB" -> KB; "MB" -> MB; "GB" -> GB; else -> return -1 }
        val milli = Math.round(value * 1000.0)
        if (milli > Long.MAX_VALUE / mult) return -1
        return milli * mult / 1000L
    }
}

enum class PeriodKind { DAILY, WEEKLY, MONTHLY, BILLING, CUSTOM }

/// Which underlying network a rule counts. ANY = every network (incl. the
/// tunnel-only fallback source); ROAMING = mobile while roaming only.
enum class NetScope { ANY, MOBILE, WIFI, ROAMING }

/// What happens at 100 %.
///  * NOTIFY: alerts only (always possible).
///  * BLOCK: new flows of the app are refused in Aethone's VPN path and open
///    ones aborted — ONLY when [Capability.blockable]; otherwise the rule
///    degrades to NOTIFY and says why. Never via addDisallowedApplication.
///  * GUIDE: notify + open the system's own per-app data settings (Android
///    has no public API for a third-party app to restrict another app's
///    background data; the user flips it there).
enum class OverAction { NOTIFY, BLOCK, GUIDE }

data class QuotaRule(
    val id: String,
    val app: String,
    val limitBytes: Long,
    val period: PeriodKind,
    val net: NetScope = NetScope.ANY,
    val action: OverAction = OverAction.NOTIFY,
    val enabled: Boolean = true,
    /// 1..31 for BILLING (a day missing in a month = that month's last day).
    val startDay: Int = 1,
    /// Calendar.MONDAY..SUNDAY constant for WEEKLY.
    val weekStart: Int = Calendar.SATURDAY,
    val customFrom: Long = 0,
    val customTo: Long = 0,
    val thresholds: List<Int> = DEFAULT_THRESHOLDS,
    /// > now: paused (no alerts, no enforcement); counting continues.
    val pausedUntil: Long = 0,
    val createdAt: Long = 0,
    val updatedAt: Long = 0,
    /// Owner round 2 — where counting starts (the rule's creation, or the
    /// last change of its network / period); usage before it never counts,
    /// so a limit added at 3 pm does not start «already over» from the
    /// morning's traffic. 0 = the window start.
    val countFrom: Long = 0,
    /// The day-bucketed own meter (AppMeter): bytes [countFrom]'s day had
    /// already used on [net] at [countFrom].
    val baseRx: Long = 0,
    val baseTx: Long = 0,
) {
    companion object {
        val DEFAULT_THRESHOLDS = listOf(50, 75, 90, 100)
    }

    /// The counted part of the window [w].
    fun counted(w: Window): Window = if (countFrom > w.start && countFrom < w.end) Window(countFrom, w.end) else w

    /// Why a rule is not valid, or null. The store refuses invalid rules.
    fun problem(): String? = when {
        id.isBlank() -> "id"
        app.isBlank() -> "app"
        limitBytes <= 0 -> "limit"
        period == PeriodKind.BILLING && startDay !in 1..31 -> "startDay"
        period == PeriodKind.WEEKLY && weekStart !in Calendar.SUNDAY..Calendar.SATURDAY -> "weekStart"
        period == PeriodKind.CUSTOM && (customFrom <= 0 || customTo <= customFrom) -> "custom"
        thresholds.any { it !in 1..100 } -> "thresholds"
        else -> null
    }
}

/// A global budget for one network (MOBILE or WIFI), cycle by start day.
data class Budget(
    val net: NetScope,
    val limitBytes: Long,
    val startDay: Int = 1,
    val enabled: Boolean = true,
    val thresholds: List<Int> = QuotaRule.DEFAULT_THRESHOLDS,
    /// Owner round 2: when the plan was added (or its count restarted).
    /// Usage before this instant never counts, so a plan registered today
    /// starts at 0 instead of the cycle's earlier traffic. 0 = cycle start.
    val since: Long = 0,
    /// The permission-free counter keeps whole local days: the bytes of
    /// [since]'s day that were already used at [since] ([rx, tx]).
    val sinceRx: Long = 0,
    val sinceTx: Long = 0,
) {
    /// The counted part of the cycle [w].
    fun counted(w: Window): Window = if (since > w.start && since < w.end) Window(since, w.end) else w
}

/// A [start, end) window in epoch ms.
data class Window(val start: Long, val end: Long) {
    val length: Long get() = end - start
    operator fun contains(t: Long): Boolean = t in start until end
}

/// Period windows on the wall clock of [tz]. Windows are RECOMPUTED from
/// the clock at every evaluation and usage is READ for the window (never a
/// running counter that could jump), so a time-zone change, a clock change,
/// a reboot or a month rollover only moves the window; nothing is reset or
/// double-booked. DST days are 23/25 h long (Calendar arithmetic).
object Periods {
    fun window(rule: QuotaRule, now: Long, tz: TimeZone = TimeZone.getDefault()): Window = when (rule.period) {
        PeriodKind.DAILY -> day(now, tz)
        PeriodKind.WEEKLY -> week(now, rule.weekStart, tz)
        PeriodKind.MONTHLY -> cycle(now, 1, tz)
        PeriodKind.BILLING -> cycle(now, rule.startDay, tz)
        PeriodKind.CUSTOM -> Window(rule.customFrom, rule.customTo)
    }

    /// The window just before [w] for the same rule (comparison / savings).
    fun previous(rule: QuotaRule, w: Window, tz: TimeZone = TimeZone.getDefault()): Window = when (rule.period) {
        PeriodKind.CUSTOM -> Window(w.start - w.length, w.start)
        else -> window(rule, w.start - 1, tz)
    }

    fun day(now: Long, tz: TimeZone): Window {
        val c = midnight(now, tz)
        val s = c.timeInMillis
        c.add(Calendar.DAY_OF_MONTH, 1)
        return Window(s, c.timeInMillis)
    }

    fun week(now: Long, weekStart: Int, tz: TimeZone): Window {
        val c = midnight(now, tz)
        val back = (c.get(Calendar.DAY_OF_WEEK) - weekStart + 7) % 7
        c.add(Calendar.DAY_OF_MONTH, -back)
        val s = c.timeInMillis
        c.add(Calendar.DAY_OF_MONTH, 7)
        return Window(s, c.timeInMillis)
    }

    /// A monthly cycle that starts on [startDay] (1..31). A start day the
    /// month does not have becomes that month's last day (31 -> 30 Apr,
    /// 28/29 Feb), and the cycle after it starts on the real day again.
    fun cycle(now: Long, startDay: Int, tz: TimeZone): Window {
        val d = startDay.coerceIn(1, 31)
        val c = midnight(now, tz)
        var start = cycleStart(c.get(Calendar.YEAR), c.get(Calendar.MONTH), d, tz)
        if (start > now) {
            // the cycle began in the PREVIOUS calendar month
            val p = Calendar.getInstance(tz).apply {
                clear(); set(c.get(Calendar.YEAR), c.get(Calendar.MONTH), 1); add(Calendar.MONTH, -1)
            }
            start = cycleStart(p.get(Calendar.YEAR), p.get(Calendar.MONTH), d, tz)
        }
        val s = Calendar.getInstance(tz).apply { timeInMillis = start }
        val next = Calendar.getInstance(tz).apply {
            clear(); set(s.get(Calendar.YEAR), s.get(Calendar.MONTH), 1); add(Calendar.MONTH, 1)
        }
        val end = cycleStart(next.get(Calendar.YEAR), next.get(Calendar.MONTH), d, tz)
        return Window(start, end)
    }

    private fun cycleStart(year: Int, month: Int, day: Int, tz: TimeZone): Long {
        val c = Calendar.getInstance(tz)
        c.clear()
        c.set(year, month, 1)
        val last = c.getActualMaximum(Calendar.DAY_OF_MONTH)
        c.set(Calendar.DAY_OF_MONTH, minOf(day, last))
        return c.timeInMillis
    }

    private fun midnight(now: Long, tz: TimeZone): Calendar = Calendar.getInstance(tz).apply {
        timeInMillis = now
        set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
    }
}

/// Measured bytes for a rule's window. [source]: "netstats" (Android's
/// NetworkStatsManager, every network, interface bytes) or "tunnel"
/// (Aethone's own meter: in-tunnel TCP payload only). [reliable] = false
/// means the number must not drive enforcement (e.g. source unavailable).
/// [lowerBound] = the real usage is at least this (tunnel meter: TCP only,
/// only while Traffic Analytics records) — safe for a block (never
/// over-counts), shown as «at least». [reason]: why a source is "none".
data class Usage(
    val up: Long,
    val down: Long,
    val source: String,
    val reliable: Boolean = true,
    val lowerBound: Boolean = false,
    val reason: String? = null,
) {
    val total: Long get() = up + down
    companion object {
        val NONE = Usage(0, 0, "none", reliable = false)
        fun unmeasured(reason: String) = Usage(0, 0, "none", reliable = false, reason = reason)
    }
}

/// What Aethone can really do for one app right now.
data class Capability(
    val blockable: Boolean,
    /// Machine reason when not blockable: vpn-off, proxy-mode, app-outside-
    /// tunnel, unrouted-start, own-app, system-app, critical-app, exempt,
    /// shared-uid-critical, shared-uid, android-too-old, store-degraded,
    /// not-installed.
    val reason: String? = null,
    /// Other packages Android counts under the same uid (shared user id):
    /// their bytes are inseparable from this app's, in NetworkStats and in
    /// the VPN path alike.
    val sharedWith: List<String> = emptyList(),
)

/// A temporary release or an extra allowance granted by the user.
data class Grant(
    val id: Long,
    val ruleId: String,
    val kind: String, // release-15m | release-1h | release-day | release-reset | extra
    val until: Long,
    val extraBytes: Long = 0,
    val createdAt: Long = 0,
)
