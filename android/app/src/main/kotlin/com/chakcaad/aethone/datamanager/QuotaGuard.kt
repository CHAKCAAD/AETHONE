package com.chakcaad.aethone.datamanager

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.PowerManager
import android.os.Process
import android.util.Log
import androidx.core.app.NotificationCompat
import com.chakcaad.aethone.AethoneVpnService
import com.chakcaad.aethone.R
import com.chakcaad.aethone.analytics.TrafficStore
import org.json.JSONArray
import org.json.JSONObject
import java.util.TimeZone
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong

/// Smart Data Manager — the runtime (docs/data-manager.md §4–§6).
///
/// ENFORCEMENT (Block) happens in exactly one place: the per-flow route
/// callback Aethone already owns (HybridRouter.route, called by zeptun for
/// every NEW TCP/UDP flow BEFORE the upstream dial). A flow whose owner uid
/// (ConnectivityManager.getConnectionOwnerUid — the same lookup Hybrid
/// Routing and Family Shield use) belongs to a blocked app is answered
/// ROUTE_REJECT (TCP RST / ICMP unreachable) — it never leaves the phone.
/// Flows already open are aborted through zeptun_revalidate_flows (the
/// Family Shield hook), asked through the VPN service's counter gate so the
/// call can never overlap the engine's destroy.
///
/// Never used for blocking: VpnService.Builder.addAllowedApplication /
/// addDisallowedApplication (an excluded app would simply bypass the tunnel
/// to the normal network). An app OUTSIDE the tunnel, the VPN off, proxy
/// mode, an unknown owner uid, Aethone itself and critical system
/// components are never "blocked": those rules degrade to Notify and say why.
///
/// Cost: evaluation is a few NetworkStatsManager binder calls on ONE
/// low-priority thread — every 60 s while the tunnel runs and a Block rule
/// exists (15 s when such an app is >= 90 %, 5 min with the screen off),
/// otherwise only when the UI asks or an inexact 30-min alarm fires. The
/// route callback does one hash-set lookup per new flow.
object QuotaGuard {
    private const val TAG = "AethoneDM"
    const val CHANNEL_ID = "aethone_data_manager"
    private const val FLOW_MAX = 4096
    private const val FAST_MS = 15_000L
    private const val NORMAL_MS = 60_000L
    private const val SLOW_MS = 300_000L

    @Volatile private var appContext: Context? = null
    /// appIds (uid % 100000) whose new flows are refused. Immutable set.
    @Volatile private var blockedAppIds: Set<Int> = emptySet()
    /// true while a routed tunnel runs and at least one Block rule exists.
    @Volatile var armed: Boolean = false
        private set
    /// true while a routed tunnel runs and any rule exists: new flows' owner
    /// uids are remembered so a block that starts LATER can also abort the
    /// flows opened before it (zeptun_revalidate_flows).
    @Volatile var tracking: Boolean = false
        private set
    @Volatile private var tunnelUp = false
    @Volatile var currentNet: NetScope? = null
        private set
    private val flowUids = ConcurrentHashMap<String, Int>()
    val refusedFlows = AtomicLong()
    val abortedFlows = AtomicLong()
    private val evalLock = Any()
    private var exec: ScheduledExecutorService? = null
    private var loop: ScheduledFuture<*>? = null
    private var netCallback: ConnectivityManager.NetworkCallback? = null
    @Volatile var lastEvalAt = 0L
        private set
    @Volatile private var nearLimit = false
    @Volatile private var lastState: JSONObject? = null
    /// Evaluation cost bookkeeping for the performance report.
    @Volatile var lastEvalMs = 0L
        private set
    val evalCount = AtomicLong()

    /// Packages that are never blocked, whatever the user configured:
    /// connectivity, telephony, system UI, Play services / Store.
    private val CRITICAL = setOf(
        "android", "com.android.systemui", "com.android.phone", "com.android.shell",
        "com.android.settings", "com.android.vending", "com.google.android.gms", "com.google.android.gsf",
        "com.google.android.ims", "com.android.mms.service", "com.android.captiveportallogin",
        "com.android.networkstack", "com.google.android.networkstack", "com.android.server.telecom",
        "com.android.bluetooth", "com.android.nfc", "com.android.location.fused",
    )

    fun init(context: Context) {
        if (appContext == null) appContext = context.applicationContext
    }

    // ------------------------------------------------------ engine path --

    private fun flowKey(proto: Int, src: ByteArray, sport: Int, dst: ByteArray, dport: Int): String {
        val sb = StringBuilder(48).append(proto).append('|')
        for (b in src) sb.append(b.toInt() and 0xff).append('.')
        sb.append(':').append(sport).append('>')
        for (b in dst) sb.append(b.toInt() and 0xff).append('.')
        return sb.append(':').append(dport).toString()
    }

    /// From HybridRouter.route (engine thread), after Family Shield let the
    /// flow through. true = refuse it. An unknown owner is never refused.
    fun refuseFlow(proto: Int, src: ByteArray, sport: Int, dst: ByteArray, dport: Int, uid: Int?): Boolean {
        if (!tracking || uid == null || uid < 0) return false
        if (armed && (uid % 100_000) in blockedAppIds) {
            refusedFlows.incrementAndGet()
            return true
        }
        if (flowUids.size >= FLOW_MAX) flowUids.clear()
        flowUids[flowKey(proto, src, sport, dst, dport)] = uid
        return false
    }

    /// From Zeptun.revalidate (engine thread): 1 = abort this open flow.
    fun revalidate(proto: Int, src: ByteArray, sport: Int, dst: ByteArray, dport: Int): Int {
        if (!armed) return 0
        val uid = flowUids[flowKey(proto, src, sport, dst, dport)] ?: return 0
        if ((uid % 100_000) in blockedAppIds) {
            abortedFlows.incrementAndGet()
            return 1
        }
        return 0
    }

    /// Unit-test seam (QuotaGuardTest): the state an evaluation would leave.
    internal fun setForTest(blocked: Set<Int>, armed: Boolean, tracking: Boolean) {
        blockedAppIds = blocked; this.armed = armed; this.tracking = tracking; flowUids.clear()
    }

    // -------------------------------------------------------- lifecycle --

    /// Whether the next tunnel start must run routed (callbacks on) so a
    /// Block rule can be enforced. Cheap (cached config).
    fun wantsRoutedStart(context: Context): Boolean = try {
        ConfigStore.get(context).read().rules.any { it.enabled && it.action == OverAction.BLOCK }
    } catch (_: Throwable) {
        false
    }

    @Synchronized
    fun onTunnelUp(context: Context) {
        init(context)
        tunnelUp = true
        val routed = AethoneVpnService.tunnelScope()?.routed == true
        armed = wantsRoutedStart(context) && routed
        tracking = routed && runCatching { ConfigStore.get(context).read().rules.isNotEmpty() }.getOrDefault(false)
        registerNet(context)
        reschedule(0)
    }

    @Synchronized
    fun onTunnelDown() {
        tunnelUp = false
        armed = false
        tracking = false
        blockedAppIds = emptySet()
        flowUids.clear()
        loop?.cancel(false)
        loop = null
        unregisterNet()
        appContext?.let { QuotaAlarm.sync(it) }
    }

    private fun executor(): ScheduledExecutorService = exec ?: ScheduledThreadPoolExecutor(1) { r ->
        Thread(r, "aethone-dm").apply { isDaemon = true; priority = Thread.MIN_PRIORITY }
    }.apply { removeOnCancelPolicy = true }.also { exec = it }

    @Synchronized
    private fun reschedule(delayMs: Long) {
        if (!tunnelUp) return
        loop?.cancel(false)
        loop = executor().schedule({
            val ctx = appContext ?: return@schedule
            try { evaluate(ctx, "tunnel") } catch (t: Throwable) { Log.w(TAG, "evaluate failed", t) }
            reschedule(cadence(ctx))
        }, delayMs, TimeUnit.MILLISECONDS)
    }

    private fun cadence(ctx: Context): Long {
        if (!armed) return SLOW_MS
        if (nearLimit) return FAST_MS
        val pm = ctx.getSystemService(Context.POWER_SERVICE) as? PowerManager
        return if (pm?.isInteractive != false) NORMAL_MS else SLOW_MS
    }

    /// Asynchronous re-evaluation (config changed, network changed).
    fun requestEvaluate(context: Context, reason: String) {
        init(context)
        executor().execute {
            try { evaluate(context.applicationContext, reason) } catch (t: Throwable) { Log.w(TAG, "evaluate failed", t) }
        }
    }

    // ------------------------------------------------- underlying network --

    /// Aethone's own uid is always outside its VPN (loop prevention), so
    /// ITS default network is the real underlying network, never the TUN.
    private fun registerNet(context: Context) {
        if (netCallback != null) return
        val cm = context.getSystemService(ConnectivityManager::class.java) ?: return
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                val n = scopeOf(caps)
                if (n != currentNet) {
                    currentNet = n
                    requestEvaluate(context, "network")
                }
            }

            override fun onLost(network: Network) {
                currentNet = null
            }
        }
        try {
            cm.registerDefaultNetworkCallback(cb)
            netCallback = cb
        } catch (t: Throwable) {
            Log.w(TAG, "network callback failed; network-scoped blocks stay off", t)
        }
        currentNet = readNet(context)
    }

    private fun unregisterNet() {
        val cb = netCallback ?: return
        netCallback = null
        try { appContext?.getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(cb) } catch (_: Throwable) {}
    }

    fun scopeOf(caps: NetworkCapabilities?): NetScope? = when {
        caps == null -> null
        caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> null
        caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ->
            if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_ROAMING)) NetScope.MOBILE else NetScope.ROAMING
        caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> NetScope.WIFI
        else -> null
    }

    fun readNet(context: Context): NetScope? = try {
        val cm = context.getSystemService(ConnectivityManager::class.java)
        scopeOf(cm?.getNetworkCapabilities(cm.activeNetwork))
    } catch (_: Throwable) {
        null
    }

    // -------------------------------------------------------- capability --

    private fun uidFor(pm: PackageManager, pkg: String): Int? = try {
        pm.getApplicationInfo(pkg, 0).uid
    } catch (_: Exception) {
        null
    }

    private fun defaultCritical(context: Context): Set<String> {
        val s = HashSet<String>()
        runCatching { android.provider.Telephony.Sms.getDefaultSmsPackage(context)?.let { s += it } }
        runCatching {
            (context.getSystemService(Context.TELECOM_SERVICE) as? android.telecom.TelecomManager)?.defaultDialerPackage?.let { s += it }
        }
        return s
    }

    fun capability(context: Context, pkg: String, exempt: Set<String>, degraded: Boolean, extraCritical: Set<String>): Capability {
        val pm = context.packageManager
        val info = try { pm.getApplicationInfo(pkg, 0) } catch (_: Exception) { return Capability(false, "not-installed") }
        if (pkg == context.packageName) return Capability(false, "own-app")
        if (info.uid % 100_000 < Process.FIRST_APPLICATION_UID) return Capability(false, "system-uid")
        if (pkg in CRITICAL || pkg in extraCritical || pkg.startsWith("com.android.providers.")) return Capability(false, "critical-app")
        val sharers = try { pm.getPackagesForUid(info.uid)?.toList() ?: listOf(pkg) } catch (_: Exception) { listOf(pkg) }
        if (sharers.any { it in CRITICAL || it in extraCritical || it == context.packageName }) return Capability(false, "shared-uid-critical")
        if ((info.flags and ApplicationInfo.FLAG_SYSTEM) != 0 && pm.getLaunchIntentForPackage(pkg) == null) {
            return Capability(false, "system-app")
        }
        if (pkg in exempt) return Capability(false, "exempt")
        if (degraded) return Capability(false, "store-degraded")
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return Capability(false, "android-too-old")
        val scope = AethoneVpnService.tunnelScope() ?: return Capability(false, "vpn-off")
        if (!scope.routed) return Capability(false, "unrouted-start")
        val inside = when (scope.appMode) {
            "allow" -> pkg in scope.apps
            "disallow" -> pkg !in scope.apps
            else -> true
        }
        if (!inside) return Capability(false, "app-outside-tunnel")
        return Capability(true)
    }

    // -------------------------------------------------------- evaluation --

    /// One full pass. Synchronous; called on the guard thread, the alarm
    /// thread or the channel's I/O thread (serialized by [evalLock]).
    /// Returns the UI state document.
    fun evaluate(context: Context, reason: String): JSONObject = synchronized(evalLock) {
        val t0 = System.nanoTime()
        val ctx = context.applicationContext
        init(ctx)
        val store = ConfigStore.get(ctx)
        val cfg = store.read()
        val now = System.currentTimeMillis()
        val tz = TimeZone.getDefault()
        val access = UsageSource.hasUsageAccess(ctx)
        val pm = ctx.packageManager
        val events = ArrayList<HistoryStore.Event>()

        // --- usage, one NetworkStats query per distinct window -------------
        val perWindow = HashMap<Window, Map<Int, UsageSource.NetBytes>?>()
        fun uidUsage(w: Window) = perWindow.getOrPut(w) { UsageSource.perUid(ctx, w) }
        val tunnelTotals = HashMap<Window, Map<String, LongArray>>()
        val uids = cfg.rules.map { it.app }.distinct().associateWith { uidFor(pm, it) }
        val usage = HashMap<String, Usage>()
        for (r in cfg.rules) {
            val w = Periods.window(r, now, tz)
            val uid = uids[r.app] ?: continue
            val nsm = if (access) uidUsage(w) else null
            if (nsm != null) {
                val nb = nsm[uid]
                usage[r.id] = Usage(nb?.up(r.net) ?: 0L, nb?.down(r.net) ?: 0L, "netstats")
            } else if (r.net == NetScope.ANY) {
                val m = tunnelTotals.getOrPut(w) {
                    try { TrafficStore.get(ctx).appTotals(w.start, w.end) } catch (t: Throwable) { emptyMap() }
                }
                val v = m[r.app]
                usage[r.id] = Usage(v?.get(0) ?: 0L, v?.get(1) ?: 0L, "tunnel")
            }
        }

        // --- global budgets (device totals; the same single source) ---------
        val budgetRules = cfg.budgets.filter { it.enabled && it.limitBytes > 0 && it.net in setOf(NetScope.MOBILE, NetScope.WIFI) }.map {
            QuotaRule("budget:${it.net.name}", "*", it.limitBytes, PeriodKind.BILLING, it.net, OverAction.NOTIFY, true, it.startDay, thresholds = it.thresholds)
        }
        val budgetUsage = HashMap<String, Usage>()
        val deviceByWindow = HashMap<Window, UsageSource.NetBytes?>()
        for (b in budgetRules) {
            val w = Periods.window(b, now, tz)
            val nb = deviceByWindow.getOrPut(w) { UsageSource.device(ctx, w) } ?: continue
            budgetUsage[b.id] = Usage(nb.up(b.net), nb.down(b.net), "netstats")
        }
        val bres = QuotaEvaluator.evaluate(budgetRules, budgetUsage, emptyList(), cfg.alertLog, { Capability(false, "budget") }, QuotaEvaluator.Profile(), null, now, tz)
        val autoPct = bres.statuses.firstOrNull { it.rule.net == cfg.saver.autoEconomyNet && it.state != QuotaEvaluator.State.UNMEASURED }?.percent

        // --- profile ---------------------------------------------------------
        val resolved = DataSaver.resolve(cfg.saver, autoPct, now, tz)
        if (resolved.profile.id != cfg.lastProfile && cfg.lastProfile.isNotEmpty()) {
            events += HistoryStore.Event("profile", null, null, "${resolved.profile.id}:${resolved.reason}")
        }

        // --- rules -----------------------------------------------------------
        val critical = defaultCritical(ctx)
        val degraded = store.degraded != null
        val caps = HashMap<String, Capability>()
        val res = QuotaEvaluator.evaluate(
            cfg.rules, usage, cfg.grants, cfg.alertLog,
            { app -> caps.getOrPut(app) { capability(ctx, app, cfg.exempt, degraded, critical) } },
            resolved.profile, currentNet ?: if (tunnelUp) null else readNet(ctx), now, tz,
        )

        // --- block set + transitions ----------------------------------------
        val blockedRuleIds = res.statuses.filter { it.blocking }.map { it.rule.id }.toSet()
        for (id in blockedRuleIds - cfg.blockedRules) {
            val r = cfg.rules.first { it.id == id }
            events += HistoryStore.Event("blocked", id, r.app, null)
        }
        for (id in cfg.blockedRules - blockedRuleIds) {
            val r = cfg.rules.firstOrNull { it.id == id }
            events += HistoryStore.Event("unblocked", id, r?.app, null)
        }
        val newIds = res.blockedApps.mapNotNull { uids[it] }.map { it % 100_000 }.toSet()
        val before = blockedAppIds
        val routedNow = tunnelUp && AethoneVpnService.tunnelScope()?.routed == true
        armed = routedNow && cfg.rules.any { it.enabled && it.action == OverAction.BLOCK }
        tracking = routedNow && cfg.rules.isNotEmpty()
        blockedAppIds = if (armed) newIds else emptySet()
        if (armed && (blockedAppIds - before).isNotEmpty()) {
            // abort the open flows of newly blocked apps
            val ok = AethoneVpnService.revalidateFlowsGated()
            if (!ok) Log.w(TAG, "revalidate not run (engine not open); new flows are refused anyway")
        }
        nearLimit = res.statuses.any { it.rule.action == OverAction.BLOCK && !it.blocking && it.percent >= 90.0 && it.state == QuotaEvaluator.State.NEAR }

        // --- alerts -----------------------------------------------------------
        val strings = cfg.strings
        for (a in res.alerts) {
            events += HistoryStore.Event("alert", a.ruleId, a.app, a.threshold.toString())
            notifyRule(ctx, strings, a, label(pm, a.app), cfg.rules.firstOrNull { it.id == a.ruleId })
        }
        for (a in bres.alerts) {
            events += HistoryStore.Event("budget-alert", a.ruleId, null, a.threshold.toString())
            notifyBudget(ctx, strings, a)
        }
        if (resolved.reason == "auto" && cfg.lastProfile != resolved.profile.id) {
            notifyText(ctx, 9000, fmt(strings["autoEconomyTitle"] ?: "Data Saver: Economy is on", emptyMap()),
                fmt(strings["autoEconomyBody"] ?: "Your budget reached {pct}%. Your rules now use {scale}% of their limits.",
                    mapOf("pct" to "${autoPct?.toInt() ?: 0}", "scale" to "${cfg.saver.economyScalePct}")))
        }

        // --- persist (expired grants dropped, alert marks, block set) -------
        val expired = cfg.grants.filter { it.until <= now }
        for (g in expired) events += HistoryStore.Event("release-ended", g.ruleId, cfg.rules.firstOrNull { it.id == g.ruleId }?.app, g.kind)
        val liveIds = cfg.rules.map { it.id }.toSet() + budgetRules.map { it.id }
        val changed = expired.isNotEmpty() || res.marks.isNotEmpty() || bres.marks.isNotEmpty() ||
            blockedRuleIds != cfg.blockedRules || resolved.profile.id != cfg.lastProfile
        if (changed) {
            try {
                store.update { c ->
                    c.copy(
                        grants = c.grants.filter { it.until > now },
                        alertLog = (c.alertLog + res.marks + bres.marks).filterKeys { it.substringBefore('|') in liveIds },
                        blockedRules = blockedRuleIds,
                        lastProfile = resolved.profile.id,
                    )
                }
            } catch (t: Throwable) {
                Log.w(TAG, "config persist failed", t)
            }
        }
        if (events.isNotEmpty()) HistoryStore.get(ctx).add(events, now)

        // --- UI state ---------------------------------------------------------
        val out = JSONObject()
        out.put("now", now).put("reason", reason)
        out.put("usageAccess", access)
        out.put("sdk", Build.VERSION.SDK_INT)
        out.put("degraded", store.degraded ?: JSONObject.NULL)
        out.put("profile", JSONObject().put("id", resolved.profile.id).put("reason", resolved.reason)
            .put("scalePct", resolved.profile.scalePct).put("enforce", resolved.profile.enforce))
        val scope = AethoneVpnService.tunnelScope()
        out.put("tunnel", JSONObject().put("up", tunnelUp && scope != null).put("routed", scope?.routed == true)
            .put("appMode", scope?.appMode ?: "off").put("armed", armed)
            .put("net", (currentNet ?: readNet(ctx))?.name ?: JSONObject.NULL)
            .put("refusedFlows", refusedFlows.get()).put("abortedFlows", abortedFlows.get()))
        out.put("rules", JSONArray().apply { res.statuses.forEach { put(statusJson(store, it, caps[it.rule.app], uids[it.rule.app])) } })
        out.put("budgets", JSONArray().apply { bres.statuses.forEach { put(statusJson(store, it, null, null)) } })
        out.put("budgetConfig", JSONArray().apply { cfg.budgets.forEach { put(store.budgetJson(it)) } })
        out.put("saver", store.saverJson(cfg.saver))
        out.put("exempt", JSONArray(cfg.exempt.toList()))
        out.put("grants", JSONArray().apply {
            cfg.grants.filter { it.until > now }.forEach { put(JSONObject().put("id", it.id).put("rule", it.ruleId).put("kind", it.kind).put("until", it.until).put("extra", it.extraBytes)) }
        })
        lastEvalMs = (System.nanoTime() - t0) / 1_000_000
        lastEvalAt = now
        evalCount.incrementAndGet()
        out.put("perf", JSONObject().put("evalMs", lastEvalMs).put("evals", evalCount.get()))
        lastState = out
        out
    }

    private fun statusJson(store: ConfigStore, s: QuotaEvaluator.Status, cap: Capability?, uid: Int?): JSONObject =
        JSONObject().put("rule", store.ruleJson(s.rule))
            .put("windowStart", s.window.start).put("windowEnd", s.window.end)
            .put("used", s.used).put("up", s.up).put("down", s.down).put("source", s.source)
            .put("effLimit", s.effLimit).put("extra", s.extraBytes).put("percent", s.percent)
            .put("state", s.state.name).put("note", s.enforcementNote ?: JSONObject.NULL)
            .put("releasedUntil", s.releasedUntil ?: JSONObject.NULL)
            .put("forecast", s.forecastEnd).put("depletionAt", s.depletionAt ?: JSONObject.NULL)
            .put("blocking", s.blocking)
            .put("blockable", cap?.blockable ?: false).put("capReason", cap?.reason ?: JSONObject.NULL)
            .put("uid", uid ?: JSONObject.NULL)

    // ----------------------------------------------------- notifications --

    private fun label(pm: PackageManager, pkg: String): String = try {
        pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
    } catch (_: Exception) {
        pkg
    }

    fun formatBytes(b: Long): String {
        var v = b.coerceAtLeast(0).toDouble()
        val units = arrayOf("B", "KB", "MB", "GB", "TB")
        var i = 0
        while (v >= 1024 && i < units.size - 1) { v /= 1024; i++ }
        return if (i == 0) "${v.toLong()} B" else String.format(java.util.Locale.US, if (v >= 100) "%.0f %s" else "%.1f %s", v, units[i])
    }

    fun fmt(t: String, vars: Map<String, String>): String {
        var s = t
        for ((k, v) in vars) s = s.replace("{$k}", v)
        return s
    }

    private fun channel(ctx: Context, strings: Map<String, String>): NotificationManager? {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, strings["channelName"] ?: "Data limits", NotificationManager.IMPORTANCE_DEFAULT),
            )
        }
        return nm
    }

    private fun notifyText(ctx: Context, id: Int, title: String, body: String) {
        val strings = try { ConfigStore.get(ctx).read().strings } catch (_: Throwable) { emptyMap() }
        val nm = channel(ctx, strings) ?: return
        if (Build.VERSION.SDK_INT >= 24 && !nm.areNotificationsEnabled()) {
            HistoryStore.get(ctx).add(listOf(HistoryStore.Event("alert-undelivered", null, null, "notifications-off")))
            return
        }
        val open = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)?.apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        val pi = open?.let { PendingIntent.getActivity(ctx, id, it, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT) }
        val n = NotificationCompat.Builder(ctx, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_aethone)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .apply { if (pi != null) setContentIntent(pi) }
            .build()
        try { nm.notify(TAG, id, n) } catch (t: Throwable) { Log.w(TAG, "notify failed", t) }
    }

    private fun notifyRule(ctx: Context, s: Map<String, String>, a: QuotaEvaluator.Alert, app: String, r: QuotaRule?) {
        val vars = mapOf("app" to app, "pct" to "${a.threshold}", "used" to formatBytes(a.used), "limit" to formatBytes(a.limit))
        val title = fmt(if (a.threshold >= 100) s["overTitle"] ?: "{app}: data limit reached" else s["alertTitle"] ?: "{app}: {pct}% of its data limit", vars)
        val body = fmt(
            when {
                a.blocked -> s["blockedBody"] ?: "{used} of {limit}. New connections of {app} are blocked in Aethone's tunnel."
                a.threshold >= 100 && r?.action == OverAction.BLOCK -> s["notBlockedBody"] ?: "{used} of {limit}. Aethone cannot block {app} right now; open Data Manager for the reason."
                else -> s["alertBody"] ?: "{used} of {limit} used."
            },
            vars,
        )
        notifyText(ctx, (a.ruleId.hashCode() and 0x7fffffff) % 8000 + 1, title, body)
    }

    private fun notifyBudget(ctx: Context, s: Map<String, String>, a: QuotaEvaluator.Alert) {
        val net = if (a.ruleId.endsWith("WIFI")) s["wifi"] ?: "Wi-Fi" else s["mobile"] ?: "Mobile"
        val vars = mapOf("net" to net, "pct" to "${a.threshold}", "used" to formatBytes(a.used), "limit" to formatBytes(a.limit))
        notifyText(ctx, if (a.ruleId.endsWith("WIFI")) 8001 else 8002,
            fmt(s["budgetTitle"] ?: "{net} budget: {pct}%", vars), fmt(s["alertBody"] ?: "{used} of {limit} used.", vars))
    }

    fun state(): JSONObject? = lastState
}
