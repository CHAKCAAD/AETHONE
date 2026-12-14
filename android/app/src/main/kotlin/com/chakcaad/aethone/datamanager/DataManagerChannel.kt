package com.chakcaad.aethone.datamanager

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import com.chakcaad.aethone.analytics.TrafficStore
import org.json.JSONArray
import org.json.JSONObject
import java.util.TimeZone
import java.util.UUID

/// Smart Data Manager — the `aethone/engine` channel methods (prefix `dm`).
/// Everything except the two settings intents runs on the analytics I/O
/// thread (MainActivity.analyticsIo); nothing here runs on the main thread.
/// Results are JSON strings (one decode on the Dart side).
object DataManagerChannel {
    val METHODS = setOf(
        "dmState", "dmUpsertRule", "dmDeleteRule", "dmSetRuleEnabled", "dmPauseRule", "dmGrant", "dmCancelGrant",
        "dmSetBudget", "dmDeleteBudget", "dmSetSaver", "dmSetExempt", "dmSetStrings", "dmHistory", "dmAppSeries",
        "dmOverview", "dmOpenUsageAccess", "dmOpenAppData", "dmOpenAppInfo", "dmOpenNotifications",
    )
    val UI_METHODS = setOf("dmOpenUsageAccess", "dmOpenAppData", "dmOpenAppInfo", "dmOpenNotifications")

    private fun store(ctx: Context) = ConfigStore.get(ctx)
    private fun history(ctx: Context) = HistoryStore.get(ctx)

    /// Main thread only: opens a system screen. Returns true when started.
    fun openUi(activity: Activity, method: String, args: Map<String, Any?>): Boolean {
        val intents = when (method) {
            "dmOpenUsageAccess" -> listOf(
                Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).setData(Uri.parse("package:${activity.packageName}")),
                Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS),
            )
            "dmOpenAppData" -> listOf(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).setData(Uri.parse("package:${args["app"]}")),
            )
            // Aethone's own App info page: where Android 13+ hides
            // ⋮ › «Allow restricted settings» (needed before Usage Access)
            "dmOpenAppInfo" -> listOf(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).setData(Uri.parse("package:${activity.packageName}")),
            )
            // app notifications off → the app's notification page; on but
            // the limit channel muted → that channel's page
            "dmOpenNotifications" -> listOfNotNull(
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && appNotificationsOn(activity) && channelExists(activity)) {
                    Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
                        .putExtra(Settings.EXTRA_CHANNEL_ID, QuotaGuard.CHANNEL_ID)
                } else {
                    null
                },
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
                } else {
                    null
                },
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).setData(Uri.parse("package:${activity.packageName}")),
            )
            else -> emptyList()
        }
        for (i in intents) {
            try {
                activity.startActivity(i)
                return true
            } catch (_: Exception) {}
        }
        return false
    }

    private fun appNotificationsOn(ctx: Context): Boolean = try {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
        Build.VERSION.SDK_INT < 24 || nm.areNotificationsEnabled()
    } catch (_: Throwable) {
        true
    }

    private fun channelExists(ctx: Context): Boolean = try {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            (ctx.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager).getNotificationChannel(QuotaGuard.CHANNEL_ID) != null
    } catch (_: Throwable) {
        false
    }

    /// Background thread. Returns a JSON string.
    fun handle(context: Context, method: String, args: Map<String, Any?>): String {
        val ctx = context.applicationContext
        val now = System.currentTimeMillis()
        fun changed(events: List<HistoryStore.Event>): String {
            history(ctx).add(events, now)
            QuotaAlarm.sync(ctx)
            return QuotaGuard.evaluate(ctx, method).toString()
        }
        return when (method) {
            "dmState" -> {
                history(ctx).compact(now)
                QuotaAlarm.sync(ctx) // re-arm after a force-stop cleared it
                QuotaGuard.evaluate(ctx, "ui").toString()
            }
            "dmUpsertRule" -> {
                val o = JSONObject(args["rule"] as String)
                if (o.optString("id").isEmpty()) o.put("id", UUID.randomUUID().toString())
                var parsed = store(ctx).ruleFrom(o) ?: return err("invalid-rule")
                var created = false
                store(ctx).update { c ->
                    val old = c.rules.firstOrNull { it.id == parsed.id }
                    created = old == null
                    // one limit per app × period × network: two «daily on
                    // mobile» limits for one app only double the alerts and
                    // hide which one blocks (owner round 2)
                    if (c.rules.any { it.id != parsed.id && sameSlot(it, parsed) }) throw IllegalArgumentException("duplicate-rule")
                    // owner round 2: a new limit — or one whose network /
                    // period changed — counts from now, not from the start
                    // of the day / week / month
                    val fresh = old == null || old.net != parsed.net || old.period != parsed.period ||
                        old.customFrom != parsed.customFrom || old.startDay != parsed.startDay || old.weekStart != parsed.weekStart
                    parsed = if (fresh) {
                        val uid = try { ctx.packageManager.getApplicationInfo(parsed.app, 0).uid } catch (_: Exception) { null }
                        val base = uid?.let { u ->
                            runCatching { AppMeter.usage(ctx, u, parsed.net, Periods.day(now, java.util.TimeZone.getDefault())) }.getOrNull()
                        }
                        parsed.copy(createdAt = old?.createdAt ?: now, updatedAt = now, countFrom = now, baseRx = base?.get(0) ?: 0, baseTx = base?.get(1) ?: 0)
                    } else {
                        parsed.copy(createdAt = old!!.createdAt, updatedAt = now, countFrom = old.countFrom, baseRx = old.baseRx, baseTx = old.baseTx)
                    }
                    parsed.problem()?.let { throw IllegalArgumentException("invalid-rule:$it") }
                    c.copy(
                        rules = if (old == null) c.rules + parsed else c.rules.map { if (it.id == parsed.id) parsed else it },
                        // a changed rule starts a fresh alert series
                        alertLog = if (old != null && (old.limitBytes != parsed.limitBytes || old.period != parsed.period || old.net != parsed.net))
                            c.alertLog.filterKeys { !it.startsWith("${parsed.id}|") } else c.alertLog,
                    )
                }
                changed(listOf(HistoryStore.Event(if (created) "rule-created" else "rule-updated", parsed.id, parsed.app, describe(parsed))))
            }
            "dmDeleteRule" -> {
                val id = args["id"] as String
                var app: String? = null
                store(ctx).update { c ->
                    app = c.rules.firstOrNull { it.id == id }?.app
                    c.copy(
                        rules = c.rules.filter { it.id != id },
                        grants = c.grants.filter { it.ruleId != id },
                        alertLog = c.alertLog.filterKeys { !it.startsWith("$id|") },
                        blockedRules = c.blockedRules - id,
                    )
                }
                changed(listOf(HistoryStore.Event("rule-deleted", id, app, null)))
            }
            "dmSetRuleEnabled" -> {
                val id = args["id"] as String
                val on = args["enabled"] == true
                var app: String? = null
                store(ctx).update { c -> c.copy(rules = c.rules.map { if (it.id == id) it.copy(enabled = on, updatedAt = now).also { r -> app = r.app } else it }) }
                changed(listOf(HistoryStore.Event(if (on) "rule-enabled" else "rule-disabled", id, app, null)))
            }
            "dmPauseRule" -> {
                val id = args["id"] as String
                val until = (args["until"] as Number?)?.toLong() ?: 0L
                var app: String? = null
                store(ctx).update { c -> c.copy(rules = c.rules.map { if (it.id == id) it.copy(pausedUntil = until, updatedAt = now).also { r -> app = r.app } else it }) }
                changed(listOf(HistoryStore.Event(if (until > now) "rule-paused" else "rule-resumed", id, app, if (until > now) until.toString() else null)))
            }
            "dmGrant" -> {
                val id = args["id"] as String
                val kind = args["kind"] as String
                val extra = (args["bytes"] as Number?)?.toLong() ?: 0L
                var ev: HistoryStore.Event? = null
                store(ctx).update { c ->
                    val r = c.rules.firstOrNull { it.id == id } ?: throw IllegalArgumentException("no-rule")
                    val tz = TimeZone.getDefault()
                    val until = if (kind == "extra") {
                        require(extra in 1..(1L shl 50)) { "invalid-extra" }
                        Periods.window(r, now, tz).end
                    } else {
                        QuotaEvaluator.releaseUntil(kind, r, now, tz) ?: throw IllegalArgumentException("invalid-kind")
                    }
                    ev = HistoryStore.Event(kind, id, r.app, if (kind == "extra") extra.toString() else until.toString())
                    c.copy(grants = c.grants + Grant(c.nextGrantId, id, kind, until, if (kind == "extra") extra else 0, now), nextGrantId = c.nextGrantId + 1)
                }
                changed(listOfNotNull(ev))
            }
            "dmCancelGrant" -> {
                val gid = (args["grantId"] as Number).toLong()
                var ev: HistoryStore.Event? = null
                store(ctx).update { c ->
                    c.grants.firstOrNull { it.id == gid }?.let { g ->
                        ev = HistoryStore.Event("grant-cancelled", g.ruleId, c.rules.firstOrNull { it.id == g.ruleId }?.app, g.kind)
                    }
                    c.copy(grants = c.grants.filter { it.id != gid })
                }
                changed(listOfNotNull(ev))
            }
            "dmSetBudget" -> {
                val b = store(ctx).budgetFrom(JSONObject(args["budget"] as String)) ?: return err("invalid-budget")
                if (b.net !in setOf(NetScope.MOBILE, NetScope.WIFI) || b.limitBytes <= 0 || b.startDay !in 1..31) return err("invalid-budget")
                // owner round 2: a NEW plan (or «restart the count») counts
                // from this moment; editing a plan keeps its start
                val tz = java.util.TimeZone.getDefault()
                val restart = args["restart"] as? Boolean == true
                runCatching { MobileCounter.sample(ctx, now, tz) }
                val today = runCatching { MobileCounter.usage(ctx, Periods.day(now, tz)) }.getOrNull()
                store(ctx).update { c ->
                    val old = c.budgets.firstOrNull { it.net == b.net }
                    val fresh = old == null || restart
                    val nb = if (fresh) {
                        b.copy(since = now, sinceRx = today?.get(0) ?: 0, sinceTx = today?.get(1) ?: 0)
                    } else {
                        b.copy(since = old!!.since, sinceRx = old.sinceRx, sinceTx = old.sinceTx)
                    }
                    c.copy(
                        budgets = c.budgets.filter { it.net != b.net } + nb,
                        alertLog = c.alertLog.filterKeys { !it.startsWith("budget:${b.net.name}|") },
                    )
                }
                changed(listOf(HistoryStore.Event("budget-set", "budget:${b.net.name}", null, "${b.limitBytes}@${b.startDay}")))
            }
            "dmDeleteBudget" -> {
                val net = args["net"] as String
                store(ctx).update { c -> c.copy(budgets = c.budgets.filter { it.net.name != net }) }
                changed(listOf(HistoryStore.Event("budget-deleted", "budget:$net", null, null)))
            }
            "dmSetSaver" -> {
                val s = store(ctx).saverFrom(JSONObject(args["saver"] as String))
                store(ctx).update { c -> c.copy(saver = s) }
                changed(listOf(HistoryStore.Event("saver-set", null, null, s.manual)))
            }
            "dmSetExempt" -> {
                @Suppress("UNCHECKED_CAST")
                val apps = (args["apps"] as? List<String>)?.toSet() ?: emptySet()
                store(ctx).update { c -> c.copy(exempt = apps) }
                changed(listOf(HistoryStore.Event("exempt-set", null, null, apps.size.toString())))
            }
            "dmSetStrings" -> {
                @Suppress("UNCHECKED_CAST")
                val m = (args["strings"] as? Map<String, String>) ?: emptyMap()
                val cur = store(ctx).read().strings
                if (cur != m) store(ctx).update { c -> c.copy(strings = m) }
                QuotaGuard.ensureChannel(ctx)
                "{}"
            }
            "dmHistory" -> history(ctx).list(args["app"] as String?, (args["limit"] as Number?)?.toInt() ?: 100).toString()
            "dmAppSeries" -> appSeries(ctx, args)
            "dmOverview" -> overview(ctx, (args["days"] as Number?)?.toInt() ?: 30)
            else -> err("unknown-method")
        }
    }

    private fun err(code: String) = JSONObject().put("error", code).toString()

    /// Same app, same period (and the same dates / start day), same network.
    internal fun sameSlot(a: QuotaRule, b: QuotaRule): Boolean =
        a.app == b.app && a.net == b.net && a.period == b.period && when (a.period) {
            PeriodKind.BILLING -> a.startDay == b.startDay
            PeriodKind.CUSTOM -> a.customFrom == b.customFrom && a.customTo == b.customTo
            PeriodKind.WEEKLY -> a.weekStart == b.weekStart
            else -> true
        }

    private fun describe(r: QuotaRule) = "${r.limitBytes}/${r.period.name}/${r.net.name}/${r.action.name}"

    private fun tzOffset(t: Long): Long = TimeZone.getDefault().getOffset(t).toLong()

    /// One app's chart: per bucket {t, mobileUp, mobileDown, wifiUp, wifiDown,
    /// roam} from NetworkStats, or {t, up, down} from the tunnel meter
    /// (source "tunnel") when Usage Access is missing.
    private fun appSeries(ctx: Context, a: Map<String, Any?>): String {
        val app = a["app"] as String
        val from = (a["from"] as Number).toLong()
        val to = (a["to"] as Number).toLong()
        val bucket = ((a["bucketMs"] as Number?)?.toLong() ?: 86_400_000L).coerceAtLeast(3_600_000L)
        val out = JSONObject()
        val uid = try { ctx.packageManager.getApplicationInfo(app, 0).uid } catch (_: Exception) { null }
        val nsm = if (uid != null) UsageSource.uidSeries(ctx, uid, Window(from, to), bucket, ::tzOffset) else null
        if (nsm != null) {
            out.put("source", "netstats")
            out.put("series", JSONArray().apply {
                nsm.toSortedMap().forEach { (t, nb) ->
                    put(JSONObject().put("t", t).put("mobileUp", nb.mobileTx).put("mobileDown", nb.mobileRx)
                        .put("wifiUp", nb.wifiTx).put("wifiDown", nb.wifiRx).put("roam", nb.roamRx + nb.roamTx))
                }
            })
            val shared = try { ctx.packageManager.getPackagesForUid(uid!!)?.toList() ?: emptyList() } catch (_: Exception) { emptyList<String>() }
            out.put("sharedUid", JSONArray(shared.filter { it != app }))
        } else if (uid != null && UsageSource.hasUsageAccess(ctx).not() && AppMeter.series(ctx, uid, from, to).isNotEmpty()) {
            // no Usage Access: Aethone's own per-network meter (in-tunnel TCP)
            out.put("source", "meter")
            out.put("series", JSONArray().apply {
                AppMeter.series(ctx, uid, from, to).toSortedMap().forEach { (t, r) ->
                    put(JSONObject().put("t", t).put("mobileUp", r[1] + r[3]).put("mobileDown", r[0] + r[2])
                        .put("wifiUp", r[5]).put("wifiDown", r[4]).put("roam", r[2] + r[3]))
                }
            })
        } else {
            out.put("source", if (uid == null) "not-installed" else "tunnel")
            val q = JSONObject().put("from", from).put("to", to).put("bucketMs", bucket)
                .put("tzOffsetMs", tzOffset(System.currentTimeMillis())).put("app", app)
            val r = try { TrafficStore.get(ctx).query(q) } catch (_: Throwable) { JSONObject() }
            out.put("series", r.optJSONArray("series") ?: JSONArray())
        }
        return out.toString()
    }

    @Volatile private var overviewCache: Pair<Long, String>? = null
    private val pastDays = java.util.concurrent.ConcurrentHashMap<Long, UsageSource.NetBytes>()

    /// Overview: device totals per day (Mobile / Wi-Fi) for the last [days]
    /// local days, and the apps of the current month per network. Cached
    /// 60 s (each day is one platform query per network).
    private fun overview(ctx: Context, days: Int): String {
        val now = System.currentTimeMillis()
        overviewCache?.let { (t, v) -> if (now - t < 60_000) return v }
        val out = JSONObject().put("usageAccess", UsageSource.hasUsageAccess(ctx))
        val tz = TimeZone.getDefault()
        if (!UsageSource.hasUsageAccess(ctx)) {
            // permission-free: whole-phone MOBILE per day from the system's
            // mobile-interface counters (MobileCounter); Wi-Fi is unknown
            runCatching { MobileCounter.sample(ctx, now, tz) }
            if (!MobileCounter.supported()) return out.toString()
            val n = days.coerceIn(1, 62)
            var day = Periods.day(now, tz)
            val since = MobileCounter.since(ctx) ?: now
            val list = ArrayList<JSONObject>()
            for (i in 0 until n) {
                if (day.end <= since) break
                val m = MobileCounter.usage(ctx, day) ?: break
                list += JSONObject().put("t", day.start).put("mobileUp", m[1]).put("mobileDown", m[0]).put("wifiUp", 0).put("wifiDown", 0)
                day = Periods.day(day.start - 1, tz)
            }
            out.put("source", "counter").put("days", JSONArray(list.reversed())).put("monthStart", Periods.cycle(now, 1, tz).start)
            return out.toString()
        }
        out.put("source", "netstats")
        val n = days.coerceIn(1, 62)
        var day = Periods.day(now, tz)
        val list = ArrayList<JSONObject>()
        for (i in 0 until n) {
            // a finished day (closed > 3 h ago, so its last NetworkStats
            // bucket is persisted) never changes: answered from memory
            // instead of 2 binder queries on every overview
            val done = day.end < now - 3 * 3_600_000L
            val nb = (if (done) pastDays[day.start] else null)
                ?: (UsageSource.device(ctx, day) ?: break).also {
                    if (done) {
                        if (pastDays.size > 70) pastDays.clear()
                        pastDays[day.start] = it
                    }
                }
            list += JSONObject().put("t", day.start).put("mobileUp", nb.mobileTx).put("mobileDown", nb.mobileRx)
                .put("wifiUp", nb.wifiTx).put("wifiDown", nb.wifiRx)
            day = Periods.day(day.start - 1, tz)
        }
        out.put("days", JSONArray(list.reversed()))
        val month = Periods.cycle(now, 1, tz)
        val prev = Periods.cycle(month.start - 1, 1, tz)
        fun apps(w: Window): JSONArray {
            val per = UsageSource.perUid(ctx, w) ?: return JSONArray()
            val pm = ctx.packageManager
            val agg = HashMap<String, UsageSource.NetBytes>()
            for ((uid, nb) in per) {
                val key = when (uid) {
                    -4 -> "~removed"
                    -5 -> "~tethering"
                    else -> try { pm.getPackagesForUid(uid)?.minOrNull() } catch (_: Exception) { null } ?: "uid:${uid % 100_000}"
                }
                agg.getOrPut(key) { UsageSource.NetBytes() }.add(nb)
            }
            return JSONArray().apply {
                agg.entries.sortedByDescending { it.value.up(NetScope.ANY) + it.value.down(NetScope.ANY) }.take(60).forEach { (k, nb) ->
                    put(JSONObject().put("app", k).put("mobileUp", nb.mobileTx).put("mobileDown", nb.mobileRx)
                        .put("wifiUp", nb.wifiTx).put("wifiDown", nb.wifiRx).put("roam", nb.roamRx + nb.roamTx))
                }
            }
        }
        out.put("monthStart", month.start).put("apps", apps(month))
        out.put("prevApps", apps(Window(prev.start, prev.start + (now - month.start).coerceAtMost(prev.length))))
        val s = out.toString()
        overviewCache = now to s
        return s
    }
}
