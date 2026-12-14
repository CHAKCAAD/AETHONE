package com.chakcaad.aethone.datamanager

import java.util.Calendar
import java.util.TimeZone

/// Data Saver profiles — pure. A profile never touches the VPN connection
/// or another app by itself: it only changes how the user's OWN rules are
/// applied (limit scale, enforcement on/off, early alerts). Switching to a
/// profile that enforces more is always a user action: a manual pick, a
/// schedule the user created, or auto-Economy the user switched on.
object DataSaver {
    const val ECONOMY = "economy"
    const val BALANCED = "balanced"
    const val UNLIMITED = "unlimited"

    data class Custom(val id: String, val name: String, val scalePct: Int, val enforce: Boolean, val earlyAlerts: Boolean)

    /// [days] bit 0 = Sunday … bit 6 = Saturday; [fromMin, toMin) minutes of
    /// the local day, wrapping past midnight when toMin <= fromMin.
    data class Schedule(val profile: String, val days: Int, val fromMin: Int, val toMin: Int, val enabled: Boolean = true)

    data class Settings(
        val manual: String = BALANCED,
        val economyScalePct: Int = 80,
        val customs: List<Custom> = emptyList(),
        val schedules: List<Schedule> = emptyList(),
        val autoEconomy: Boolean = false,
        val autoEconomyPct: Int = 90,
        /// Which budget drives auto-Economy (MOBILE by default).
        val autoEconomyNet: NetScope = NetScope.MOBILE,
    )

    data class Resolved(val profile: QuotaEvaluator.Profile, val reason: String)

    fun profileFor(id: String, s: Settings): QuotaEvaluator.Profile = when (id) {
        ECONOMY -> QuotaEvaluator.Profile(ECONOMY, s.economyScalePct.coerceIn(10, 100), enforce = true, earlyAlerts = true)
        UNLIMITED -> QuotaEvaluator.Profile(UNLIMITED, 100, enforce = false, earlyAlerts = false)
        BALANCED -> QuotaEvaluator.Profile(BALANCED)
        else -> s.customs.firstOrNull { it.id == id }
            ?.let { QuotaEvaluator.Profile(it.id, it.scalePct.coerceIn(10, 100), it.enforce, it.earlyAlerts) }
            ?: QuotaEvaluator.Profile(BALANCED)
    }

    /// Priority: auto-Economy (budget at X %) > an active schedule > manual.
    fun resolve(s: Settings, budgetPercent: Double?, now: Long, tz: TimeZone = TimeZone.getDefault()): Resolved {
        if (s.autoEconomy && budgetPercent != null && budgetPercent >= s.autoEconomyPct) {
            return Resolved(profileFor(ECONOMY, s), "auto")
        }
        val active = s.schedules.firstOrNull { it.enabled && inSchedule(it, now, tz) }
        if (active != null) return Resolved(profileFor(active.profile, s), "schedule")
        return Resolved(profileFor(s.manual, s), "manual")
    }

    fun inSchedule(x: Schedule, now: Long, tz: TimeZone): Boolean {
        val c = Calendar.getInstance(tz).apply { timeInMillis = now }
        val min = c.get(Calendar.HOUR_OF_DAY) * 60 + c.get(Calendar.MINUTE)
        val dow = c.get(Calendar.DAY_OF_WEEK) - 1 // 0 = Sunday
        fun day(d: Int) = (x.days shr ((d + 7) % 7)) and 1 == 1
        return if (x.toMin > x.fromMin) {
            day(dow) && min >= x.fromMin && min < x.toMin
        } else {
            // overnight: the evening part belongs to today, the morning part to yesterday's entry
            (day(dow) && min >= x.fromMin) || (day(dow - 1) && min < x.toMin)
        }
    }
}
