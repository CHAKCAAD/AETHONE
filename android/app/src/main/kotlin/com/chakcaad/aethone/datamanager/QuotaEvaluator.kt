package com.chakcaad.aethone.datamanager

import java.util.TimeZone

/// Smart Data Manager — one evaluation pass, pure (no Android, no I/O).
/// Input: rules, the measured usage of each rule's window, grants, the
/// alert log, what Aethone can enforce per app, the active profile and the
/// current underlying network. Output: a status per rule, the alerts to
/// post (deduplicated: one per threshold per period) and the set of
/// packages whose flows the VPN path must refuse.
///
/// Fail-safe: a block needs (1) a BLOCK rule, enabled, not paused, not
/// released; (2) reliable usage >= the effective limit; (3) the profile
/// allows enforcement; (4) the app is blockable now; (5) for a network-
/// scoped rule, the CURRENT underlying network is known and matches. Any
/// doubt -> no block (the rule still notifies).
object QuotaEvaluator {

    enum class State { DISABLED, PAUSED, EXPIRED, UNMEASURED, OK, WARN, NEAR, OVER, RELEASED, BLOCKED }

    data class Profile(
        val id: String = "balanced",
        /// Effective limit = limit * scalePct / 100 (Economy < 100).
        val scalePct: Int = 100,
        /// false (Unlimited): rules count and report, nothing is blocked.
        val enforce: Boolean = true,
        /// false: no threshold alerts except 100 %.
        val earlyAlerts: Boolean = true,
    )

    data class Status(
        val rule: QuotaRule,
        val window: Window,
        val used: Long,
        val up: Long,
        val down: Long,
        val source: String,
        val effLimit: Long,
        val extraBytes: Long,
        val percent: Double,
        val state: State,
        /// BLOCK rule that cannot block here: why (null otherwise).
        val enforcementNote: String?,
        val releasedUntil: Long?,
        val forecastEnd: Long,
        /// Epoch ms the limit is projected to be reached; null = not in this window.
        val depletionAt: Long?,
        /// This rule currently wants its app refused (state BLOCKED).
        val blocking: Boolean,
    )

    data class Alert(val ruleId: String, val app: String, val threshold: Int, val used: Long, val limit: Long, val blocked: Boolean)

    data class Result(
        val statuses: List<Status>,
        val alerts: List<Alert>,
        /// alert-log marks to persist: "ruleId|threshold" -> firedAt
        val marks: Map<String, Long>,
        val blockedApps: Set<String>,
    )

    private const val MIN_ELAPSED_MS = 3_600_000L

    fun evaluate(
        rules: List<QuotaRule>,
        usage: Map<String, Usage>,
        grants: List<Grant>,
        alertLog: Map<String, Long>,
        capability: (String) -> Capability,
        profile: Profile,
        currentNet: NetScope?,
        now: Long,
        tz: TimeZone = TimeZone.getDefault(),
    ): Result {
        val statuses = ArrayList<Status>()
        val alerts = ArrayList<Alert>()
        val marks = HashMap<String, Long>()
        val blocked = HashSet<String>()
        for (r in rules) {
            val w = Periods.window(r, now, tz)
            val u = usage[r.id] ?: Usage.NONE
            val extra = grants.filter { it.ruleId == r.id && it.kind == "extra" && it.until > now && it.createdAt >= w.start }
                .sumOf { it.extraBytes.coerceAtLeast(0) }
            val scaled = scale(r.limitBytes, profile.scalePct)
            val eff = sat(scaled, extra)
            val release = grants.filter { it.ruleId == r.id && it.kind.startsWith("release") && it.until > now }.maxOfOrNull { it.until }
            val pct = if (eff > 0) u.total.toDouble() * 100.0 / eff.toDouble() else 0.0
            val elapsed = (now - w.start).coerceAtLeast(MIN_ELAPSED_MS)
            val rate = u.total.toDouble() / elapsed.toDouble() // bytes per ms
            val remainingMs = (w.end - now).coerceAtLeast(0)
            val forecast = u.total + (rate * remainingMs).toLong()
            val depletion = if (rate > 0 && u.total < eff) {
                val at = now + ((eff - u.total) / rate).toLong()
                if (at < w.end) at else null
            } else null

            val cap = capability(r.app)
            var note: String? = null
            var blocking = false
            val state = when {
                !r.enabled -> State.DISABLED
                r.period == PeriodKind.CUSTOM && now >= r.customTo -> State.EXPIRED
                r.period == PeriodKind.CUSTOM && now < r.customFrom -> State.OK
                r.pausedUntil > now -> State.PAUSED
                u.source == "none" -> State.UNMEASURED
                release != null -> State.RELEASED
                u.total >= eff -> {
                    if (r.action == OverAction.BLOCK) {
                        note = blockNote(r, u, cap, profile, currentNet)
                        blocking = note == null
                    }
                    if (blocking) State.BLOCKED else State.OVER
                }
                pct >= 90.0 -> State.NEAR
                pct >= (r.thresholds.minOrNull() ?: 50).toDouble() -> State.WARN
                else -> State.OK
            }
            if (r.action == OverAction.BLOCK && note == null && !blocking) {
                // not over the limit yet: still tell the user whether a
                // block would really happen here
                note = blockNote(r, u, cap, profile, currentNet)
            }
            if (blocking) blocked += r.app

            // alerts: only for an active, measured rule; one per threshold per window
            if (state in setOf(State.OK, State.WARN, State.NEAR, State.OVER, State.BLOCKED)) {
                val crossed = r.thresholds.filter { pct >= it.toDouble() }.sorted()
                val pending = crossed.filter { t -> (alertLog["${r.id}|$t"] ?: Long.MIN_VALUE) < w.start }
                if (pending.isNotEmpty()) {
                    val top = pending.last()
                    for (t in pending) marks["${r.id}|$t"] = now
                    if (profile.earlyAlerts || top >= 100) {
                        alerts += Alert(r.id, r.app, top, u.total, eff, blocking)
                    }
                }
            }
            statuses += Status(
                r, w, u.total, u.up, u.down, u.source, eff, extra, pct, state, note,
                release, forecast, depletion, blocking,
            )
        }
        return Result(statuses, alerts, marks, blocked)
    }

    /// null = the block can really happen; else the reason it degrades to notify.
    private fun blockNote(r: QuotaRule, u: Usage, cap: Capability, p: Profile, net: NetScope?): String? = when {
        !p.enforce -> "profile-unlimited"
        !u.reliable -> "usage-unreliable"
        !cap.blockable -> cap.reason ?: "not-blockable"
        r.net != NetScope.ANY && net == null -> "network-unknown"
        !netMatches(r.net, net) -> "other-network"
        else -> null
    }

    /// MOBILE counts every cellular network (roaming included); ROAMING
    /// only roaming cellular; WIFI only Wi-Fi.
    fun netMatches(rule: NetScope, current: NetScope?): Boolean = when (rule) {
        NetScope.ANY -> true
        NetScope.MOBILE -> current == NetScope.MOBILE || current == NetScope.ROAMING
        NetScope.ROAMING -> current == NetScope.ROAMING
        NetScope.WIFI -> current == NetScope.WIFI
    }

    fun scale(limit: Long, pct: Int): Long {
        val p = pct.coerceIn(1, 100).toLong()
        return if (limit > Long.MAX_VALUE / p) limit / 100 * p else limit * p / 100
    }

    private fun sat(a: Long, b: Long): Long = if (Long.MAX_VALUE - a < b) Long.MAX_VALUE else a + b

    /// Release end for a kind (null = unknown kind).
    fun releaseUntil(kind: String, rule: QuotaRule, now: Long, tz: TimeZone = TimeZone.getDefault()): Long? = when (kind) {
        "release-15m" -> now + 15 * 60_000L
        "release-1h" -> now + 3_600_000L
        "release-day" -> Periods.day(now, tz).end
        "release-reset" -> Periods.window(rule, now, tz).end
        else -> null
    }
}
