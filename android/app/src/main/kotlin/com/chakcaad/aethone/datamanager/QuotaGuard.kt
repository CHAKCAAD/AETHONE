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
import com.chakcaad.aethone.analytics.TrafficMeter
import com.chakcaad.aethone.analytics.TrafficStore
import org.json.JSONArray
import org.json.JSONObject
import java.util.TimeZone
import java.util.concurrent.ConcurrentHashMap
import java.net.InetAddress
import java.net.InetSocketAddress
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

/// Smart Data Manager — the runtime (docs/data-manager.md §4–§6, §8).
///
/// ENFORCEMENT (Block) happens in exactly one place: the per-flow route
/// callback Aethone already owns (HybridRouter.route, called by zeptun for
/// every NEW TCP/UDP flow BEFORE the upstream dial). A flow whose owner uid
/// (ConnectivityManager.getConnectionOwnerUid — the same lookup Hybrid
/// Routing and Family Shield use) is in the current [BlockSet] for the
/// CURRENT underlying network is answered ROUTE_REJECT (TCP RST / ICMP
/// unreachable) — it never leaves the phone. Flows already open are aborted
/// through zeptun_revalidate_flows (the Family Shield hook), asked through
/// the VPN service's counter gate so the call can never overlap the
/// engine's destroy.
///
/// Phase 2 (hardening + battery):
///  * open flows: a flow opened before its app was blocked (even before the
///    rule existed, or while no layer needed its owner) is resolved at
///    revalidation through the same platform lookup ([revalidate]); the
///    [FlowTable] is only a bounded LRU cache of owners. A flow whose owner
///    cannot be resolved is never attributed — it is counted and the UI says
///    enforcement is partial until that connection reconnects;
///  * the owner lookup per NEW flow happens only while some app is really
///    blocked (or another layer needs it anyway) — no binder call per flow
///    just because a rule exists;
///  * network switch: blocks carry their rule's network scope and are
///    matched per flow against [currentNet] (BlockSet) — no stale Wi-Fi
///    block on mobile, no window where the old block set applies; the
///    network is tracked by its Network handle (an onLost of the OLD network
///    after the new one arrived does not blank the new one);
///  * one session generation: work started for an earlier tunnel never
///    publishes into a later one (VPN reconnect, stop during evaluation);
///  * scheduling (GuardSchedule): event-driven + exact clock edges; polling
///    only while a tunnel runs and an enabled rule exists, gated by the
///    tunnel's own byte counter so an idle tunnel makes no NetworkStats
///    query; the guard thread exits when nothing is scheduled.
///
/// Never used for blocking: VpnService.Builder.addAllowedApplication /
/// addDisallowedApplication (an excluded app would simply bypass the tunnel
/// to the normal network). An app OUTSIDE the tunnel, the VPN off, proxy
/// mode, an unknown owner uid, a shared uid, Aethone itself and critical
/// system components are never "blocked": those rules degrade to Notify and
/// say why.
object QuotaGuard {
    private const val TAG = "AethoneDM"
    /// v2: IMPORTANCE_HIGH (heads-up on screen). A channel's importance can
    /// never be raised after it was created, so the alert channel got a new
    /// id; the old DEFAULT-importance channel is deleted on first use.
    const val CHANNEL_ID = "aethone_data_alerts_v2"
    private const val OLD_CHANNEL_ID = "aethone_data_manager"
    /// Owner lookups one revalidation pass may spend on flows the table does
    /// not know (each is one binder call on an engine worker thread).
    private const val REVAL_LOOKUP_BUDGET = 512
    /// A uid resolved as "unknown" is cached with this marker.
    private const val UID_UNRESOLVED = -1

    @Volatile private var appContext: Context? = null
    /// The enforcement snapshot of the last evaluation (immutable).
    @Volatile private var blockSet: BlockSet = BlockSet.EMPTY
    /// true while a routed tunnel runs and at least one enabled Block rule
    /// exists: new flows are checked and recorded.
    @Volatile var armed: Boolean = false
        private set
    /// Kept for the route callback: same as [armed] since phase 2 (Notify /
    /// Guide rules need no per-flow work at all).
    val tracking: Boolean get() = armed
    /// Whether the route callback must resolve every new flow's owner for
    /// the quota: only while some app is blocked now (to refuse it). When no
    /// app is blocked the owner is recorded only if another layer looked it
    /// up anyway; the rest is resolved at revalidation.
    val needsUid: Boolean get() = armed && !blockSet.isEmpty
    @Volatile private var tunnelUp = false
    @Volatile var currentNet: NetScope? = null
        private set
    @Volatile private var currentNetwork: Network? = null
    /// Bumped on every tunnel up / down: an evaluation publishes its runtime
    /// state only into the session it started in.
    private val session = AtomicLong()
    /// Bumped on every underlying-network change.
    private val netGeneration = AtomicLong()
    private val flows = FlowTable()
    val refusedFlows = AtomicLong()
    val abortedFlows = AtomicLong()
    /// Open flows a revalidation could not attribute (owner unknown / lookup
    /// budget spent) since the current block began — the UI's «partial».
    val unresolvedOpenFlows = AtomicLong()
    val resolvedByLookup = AtomicLong()
    private val revalBudget = AtomicInteger(0)
    private val evalLock = Any()
    private var exec: ScheduledThreadPoolExecutor? = null
    private var loop: ScheduledFuture<*>? = null
    private val evalQueued = AtomicBoolean(false)
    private var netCallback: ConnectivityManager.NetworkCallback? = null
    @Volatile var lastEvalAt = 0L
        private set
    @Volatile private var lastFullAt = 0L
    @Volatile private var lastFullTunnelBytes: Long? = null
    @Volatile private var headroom: Long? = null
    @Volatile private var lastTickBytes: Long? = null
    /// rule id → (window start, the usage the last pass settled on).
    private val lastEstimate = ConcurrentHashMap<String, Pair<Long, Long>>()
    @Volatile private var lastTickAt = 0L
    @Volatile private var nearLimit = false
    @Volatile private var nextBoundary: Long? = null
    @Volatile private var anyEnabled = false
    @Volatile private var lastState: JSONObject? = null
    @Volatile private var lastError: String? = null
    /// Evaluation cost bookkeeping for the performance report.
    @Volatile var lastEvalMs = 0L
        private set
    val evalCount = AtomicLong()
    /// Instrumentation (battery tests / perf report).
    val ticks = AtomicLong()
    val gatedSkips = AtomicLong()
    val netCallbacksRegistered = AtomicLong()
    val netCallbacksUnregistered = AtomicLong()

    /// Unit-test seams.
    @Volatile internal var ownerLookupForTest: ((Int, ByteArray, Int, ByteArray, Int) -> Int)? = null
    @Volatile internal var nowForTest: (() -> Long)? = null
    @Volatile internal var scopeForTest: AethoneVpnService.Companion.TunnelScope? = null
    private fun now(): Long = nowForTest?.invoke() ?: System.currentTimeMillis()
    private fun liveScope(): AethoneVpnService.Companion.TunnelScope? = scopeForTest ?: AethoneVpnService.tunnelScope()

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

    /// From HybridRouter.route (engine thread), after Family Shield let the
    /// flow through. true = refuse it. An unknown owner is never refused.
    /// Also keeps the flow table honest: the 5-tuple's entry is replaced by
    /// this flow's owner, or removed when this flow's owner is unknown.
    fun refuseFlow(proto: Int, src: ByteArray, sport: Int, dst: ByteArray, dport: Int, uid: Int?): Boolean {
        if (!armed) return false
        val key = flows.key(proto, src, sport, dst, dport)
        if (uid == null || uid < 0) {
            flows.remove(key)
            return false
        }
        if (blockSet.blocks(uid, currentNet, now())) {
            refusedFlows.incrementAndGet()
            return true
        }
        flows.put(key, uid)
        return false
    }

    /// From dev.zeptun.Zeptun.meter (engine thread): a TCP flow closed.
    fun onFlowClosed(proto: Int, src: ByteArray, sport: Int, dst: ByteArray, dport: Int) {
        if (!armed) return
        flows.remove(flows.key(proto, src, sport, dst, dport))
    }

    /// From Zeptun.revalidate (engine thread): 1 = abort this open flow.
    /// A flow the table does not know is resolved through the platform's
    /// owner lookup (bounded per pass); still unknown → kept and counted.
    fun revalidate(proto: Int, src: ByteArray, sport: Int, dst: ByteArray, dport: Int): Int {
        if (!armed) return 0
        val bs = blockSet
        if (bs.isEmpty) return 0
        val key = flows.key(proto, src, sport, dst, dport)
        var uid = flows.get(key)
        if (uid == null) {
            if (revalBudget.getAndDecrement() > 0) {
                val u = lookupOwner(proto, src, sport, dst, dport)
                if (u >= 0) {
                    resolvedByLookup.incrementAndGet()
                    flows.put(key, u)
                    uid = u
                } else {
                    flows.put(key, UID_UNRESOLVED)
                    unresolvedOpenFlows.incrementAndGet()
                    return 0
                }
            } else {
                revalBudget.incrementAndGet()
                unresolvedOpenFlows.incrementAndGet()
                return 0
            }
        }
        if (uid < 0) return 0
        if (bs.blocks(uid, currentNet, now())) {
            abortedFlows.incrementAndGet()
            flows.remove(key)
            return 1
        }
        return 0
    }

    private fun lookupOwner(proto: Int, src: ByteArray, sport: Int, dst: ByteArray, dport: Int): Int {
        ownerLookupForTest?.let { return it(proto, src, sport, dst, dport) }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return -1
        if (proto != 6 && proto != 17) return -1
        val cm = appContext?.getSystemService(ConnectivityManager::class.java) ?: return -1
        return try {
            cm.getConnectionOwnerUid(
                proto,
                InetSocketAddress(InetAddress.getByAddress(src), sport),
                InetSocketAddress(InetAddress.getByAddress(dst), dport),
            )
        } catch (_: Exception) {
            -1
        }
    }

    /// Asks zeptun to re-check every open flow, with a fresh lookup budget.
    private fun requestRevalidation(): Boolean {
        revalBudget.set(REVAL_LOOKUP_BUDGET)
        val ok = AethoneVpnService.revalidateFlowsGated()
        if (!ok) Log.w(TAG, "revalidate not run (engine not open); new flows are refused anyway")
        return ok
    }

    /// Unit-test seam (QuotaGuardTest): the state an evaluation would leave.
    /// [blocked] uids block on every network until [validUntil].
    internal fun setForTest(blocked: Set<Int>, armed: Boolean, tracking: Boolean = armed, validUntil: Long = Long.MAX_VALUE) {
        setBlockSetForTest(BlockSet(blocked.associateWith { setOf(NetScope.ANY) }, validUntil), armed && tracking)
        flows.clear()
        unresolvedOpenFlows.set(0); resolvedByLookup.set(0)
    }

    internal fun setBlockSetForTest(bs: BlockSet, armed: Boolean) {
        blockSet = bs; this.armed = armed
        revalBudget.set(REVAL_LOOKUP_BUDGET)
    }

    internal fun setNetForTest(net: NetScope?) { currentNet = net }
    internal val flowTableForTest: FlowTable get() = flows
    internal fun blockSetForTest(): BlockSet = blockSet

    // -------------------------------------------------------- lifecycle --

    /// Whether the next tunnel start must run routed (callbacks on) so a
    /// Block rule can be enforced. Cheap (cached config).
    fun wantsRoutedStart(context: Context): Boolean = try {
        // owner round 2: any enabled app limit — the per-app meter
        // (AppMeter) needs the flow callbacks for on-time alerts and for
        // Mobile / Wi-Fi limits without Usage Access, not only Block
        ConfigStore.get(context).read().rules.any { it.enabled }
    } catch (_: Throwable) {
        false
    }

    @Synchronized
    fun onTunnelUp(context: Context) {
        init(context)
        session.incrementAndGet()
        tunnelUp = true
        blockSet = BlockSet.EMPTY
        flows.clear()
        unresolvedOpenFlows.set(0)
        lastFullTunnelBytes = null
        lastFullAt = 0
        val cfg = runCatching { ConfigStore.get(context).read() }.getOrNull()
        val routed = liveScope()?.routed == true
        armed = routed && cfg?.rules?.any { it.enabled && it.action == OverAction.BLOCK } == true
        anyEnabled = cfg != null && (cfg.rules.any { it.enabled } || cfg.budgets.any { it.enabled })
        syncMeter(context, routed && cfg?.rules?.any { it.enabled } == true)
        if (armed || AppMeter.active) registerNet(context)
        if (anyEnabled) reschedule(0)
    }

    /// Starts / stops the per-app meter (tunnel routed + an enabled rule).
    private fun syncMeter(context: Context, want: Boolean) {
        val ctx = context.applicationContext
        if (want && !AppMeter.active) {
            AppMeter.start { requestEvaluate(ctx, "live") }
        } else if (!want && AppMeter.active) {
            AppMeter.stop(ctx)
        }
    }

    @Synchronized
    fun onTunnelDown() {
        session.incrementAndGet()
        tunnelUp = false
        armed = false
        blockSet = BlockSet.EMPTY
        flows.clear()
        unresolvedOpenFlows.set(0)
        lastFullTunnelBytes = null
        loop?.cancel(false)
        loop = null
        AppMeter.stop(appContext)
        unregisterNet()
        appContext?.let { QuotaAlarm.sync(it) }
    }

    /// Whether the in-tunnel loop is running (the alarm then skips).
    val loopActive: Boolean get() = tunnelUp && loop != null

    internal val loopScheduledForTest: Boolean get() = loop?.let { !it.isDone } == true
    internal val netCallbackForTest: ConnectivityManager.NetworkCallback? get() = netCallback

    // one executor for the process: created under the monitor (the network
    // callback, the channel thread and the loop can race to create it)
    @Synchronized
    private fun executor(): ScheduledThreadPoolExecutor = exec ?: ScheduledThreadPoolExecutor(1) { r ->
        Thread(r, "aethone-dm").apply { isDaemon = true; priority = Thread.MIN_PRIORITY }
    }.apply {
        removeOnCancelPolicy = true
        // battery: the guard thread exits when nothing is scheduled (VPN
        // off / no rule) instead of parking for the life of the process
        setKeepAliveTime(30, TimeUnit.SECONDS)
        allowCoreThreadTimeOut(true)
    }.also { exec = it }

    /// Number of live guard threads (battery regression tests).
    internal val guardThreadsForTest: Int get() = exec?.poolSize ?: 0
    internal val queuedTasksForTest: Int get() = exec?.queue?.size ?: 0

    @Synchronized
    private fun reschedule(delayMs: Long) {
        loop?.cancel(false)
        loop = null
        if (!tunnelUp || !anyEnabled) return
        val s = session.get()
        loop = executor().schedule({ tick(s) }, delayMs, TimeUnit.MILLISECONDS)
    }

    /// One loop tick: gate, maybe a full pass, schedule the next one.
    private fun tick(s: Long) {
        if (s != session.get()) return
        ticks.incrementAndGet()
        val ctx = appContext ?: return
        val now = now()
        val bytes = AethoneVpnService.tunnelBytes()
        val delta = if (bytes != null && lastFullTunnelBytes != null) bytes - lastFullTunnelBytes!! else null
        val atEdge = nextBoundary?.let { now >= it } == true
        if (atEdge || lastFullAt == 0L || GuardSchedule.needsFullEvaluation(delta, headroom, now - lastFullAt, armed)) {
            try { evaluate(ctx, "tunnel") } catch (t: Throwable) { Log.w(TAG, "evaluate failed", t) }
        } else {
            gatedSkips.incrementAndGet()
        }
        if (s != session.get()) return
        val pm = ctx.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val base = GuardSchedule.cadence(tunnelUp, anyEnabled, armed, nearLimit, pm?.isInteractive != false)
        // owner round 2: the next tick comes sooner while the tunnel moves
        // fast relative to what is left (a video near a 20 MB limit), later
        // when idle. A tick is one in-process counter read; NetworkStats is
        // queried only when the gate says a limit / alert may be crossed.
        val rate = if (bytes != null && lastTickBytes != null && now > lastTickAt) (bytes - lastTickBytes!!).toDouble() / (now - lastTickAt) else null
        lastTickBytes = bytes
        lastTickAt = now
        val left = headroom?.let { h -> (h - (if (bytes != null && lastFullTunnelBytes != null) bytes - lastFullTunnelBytes!! else 0L)).coerceAtLeast(0) }
        val adapted = GuardSchedule.adaptiveDelay(base, left, rate)
        GuardSchedule.nextDelay(adapted, nextBoundary, now())?.let { synchronized(this) { if (s == session.get()) reschedule(it) } }
    }

    /// Asynchronous re-evaluation (config changed, network changed).
    /// Coalesced: requests that arrive while one is queued share it.
    fun requestEvaluate(context: Context, reason: String) {
        init(context)
        if (!evalQueued.compareAndSet(false, true)) return
        executor().execute {
            evalQueued.set(false)
            try { evaluate(context.applicationContext, reason) } catch (t: Throwable) { Log.w(TAG, "evaluate failed", t) }
        }
    }

    // ------------------------------------------------- underlying network --

    /// Aethone's own uid is always outside its VPN (loop prevention), so
    /// ITS default network is the real underlying network, never the TUN.
    /// Registered only while a tunnel runs with an enabled Block rule (the
    /// only consumer of the live network); one callback at most.
    @Synchronized
    private fun registerNet(context: Context) {
        if (netCallback != null) return
        val cm = context.getSystemService(ConnectivityManager::class.java) ?: return
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                // a default network that carries no Wi-Fi / cellular transport
                // of its own (a VPN on old Android, a transition) is resolved
                // from the underlying networks instead of "unknown"
                onNetwork(context, network, scopeOf(caps, roamingHint(context)) ?: readNet(context))
            }

            override fun onLost(network: Network) {
                // only the network we are on: on a switch the new default's
                // onAvailable / onCapabilitiesChanged can come BEFORE the old
                // one's onLost. The next default (if any) is read at once so
                // the gap is not reported as "unknown" until its callback.
                if (network == currentNetwork) onNetwork(context, null, readNet(context))
            }
        }
        try {
            cm.registerDefaultNetworkCallback(cb)
            netCallback = cb
            netCallbacksRegistered.incrementAndGet()
        } catch (t: Throwable) {
            Log.w(TAG, "network callback failed; network-scoped blocks stay off", t)
        }
        if (currentNetwork == null) currentNet = readNet(context)
    }

    /// A network event (ConnectivityThread). The new network applies to the
    /// very next flow (BlockSet matches per flow); open flows of apps that
    /// become blocked on it are revalidated; the UI state is re-evaluated.
    internal fun onNetwork(context: Context, network: Network?, scope: NetScope?) {
        val before = currentNet
        currentNetwork = network
        if (scope == before) return
        currentNet = scope
        netGeneration.incrementAndGet()
        val s = session.get()
        if (armed && blockSet.newlyBlockedOn(scope, before, now()).isNotEmpty()) {
            executor().execute { if (s == session.get() && armed) requestRevalidation() }
        }
        requestEvaluate(context, "network")
    }

    @Synchronized
    private fun unregisterNet() {
        val cb = netCallback ?: return
        netCallback = null
        currentNetwork = null
        // without the callback nothing keeps the value fresh: a stale
        // Wi-Fi/Mobile from the last session must never be reported again
        currentNet = null
        try {
            appContext?.getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(cb)
            netCallbacksUnregistered.incrementAndGet()
        } catch (_: Throwable) {}
    }

    /// Wi-Fi / Mobile / Roaming of one network's capabilities.
    ///  * A VPN network (Android 12+) carries its UNDERLYING transports, so
    ///    a VPN's caps are resolved to the real Wi-Fi / cellular network
    ///    instead of "unknown".
    ///  * NET_CAPABILITY_NOT_ROAMING exists only since Android 9 (API 28):
    ///    on Android 7–8 its absence used to turn EVERY mobile network into
    ///    «Roaming» (so Mobile rules never matched). Older releases ask the
    ///    TelephonyManager instead ([roamingHint]).
    fun scopeOf(caps: NetworkCapabilities?, roamingHint: (() -> Boolean)? = null): NetScope? = when {
        caps == null -> null
        caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> NetScope.WIFI
        caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> {
            val roaming = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_ROAMING)
            } else {
                roamingHint?.invoke() == true
            }
            if (roaming) NetScope.ROAMING else NetScope.MOBILE
        }
        else -> null
    }

    private fun roamingHint(context: Context): () -> Boolean = {
        try {
            (context.getSystemService(Context.TELEPHONY_SERVICE) as? android.telephony.TelephonyManager)?.isNetworkRoaming == true
        } catch (_: Throwable) {
            false
        }
    }

    /// The network the phone really uses right now (never the TUN).
    /// Aethone's own uid is outside its VPN, so its default network normally
    /// IS the underlying one; when it is not (another VPN app, a transition
    /// with no default yet), the non-VPN internet networks are inspected:
    /// validated first, Wi-Fi preferred (Android itself prefers it).
    fun readNet(context: Context): NetScope? = try {
        val cm = context.getSystemService(ConnectivityManager::class.java)
        if (cm == null) {
            null
        } else {
            val hint = roamingHint(context)
            val activeCaps = cm.activeNetwork?.let { cm.getNetworkCapabilities(it) }
            val direct = if (activeCaps != null && !activeCaps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) scopeOf(activeCaps, hint) else null
            direct ?: (if (activeCaps != null) scopeOf(activeCaps, hint) else null) ?: run {
                @Suppress("DEPRECATION")
                val nets = cm.allNetworks.mapNotNull { n ->
                    cm.getNetworkCapabilities(n)?.takeIf {
                        !it.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                            it.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                    }
                }
                val validated = nets.filter { it.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) }.ifEmpty { nets }
                val pick = validated.firstOrNull { it.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) } ?: validated.firstOrNull()
                scopeOf(pick, hint)
            }
        }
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
        val sharers = try { pm.getPackagesForUid(info.uid)?.toList() ?: listOf(pkg) } catch (_: Exception) { listOf(pkg) }
        val others = sharers.filter { it != pkg }.sorted()
        if (info.uid % 100_000 < Process.FIRST_APPLICATION_UID) return Capability(false, "system-uid", others)
        if (pkg in CRITICAL || pkg in extraCritical || pkg.startsWith("com.android.providers.")) return Capability(false, "critical-app", others)
        if (sharers.any { it in CRITICAL || it in extraCritical || it == context.packageName }) return Capability(false, "shared-uid-critical", others)
        if ((info.flags and ApplicationInfo.FLAG_SYSTEM) != 0 && pm.getLaunchIntentForPackage(pkg) == null) {
            return Capability(false, "system-app", others)
        }
        // Phase 2: Android counts AND routes a shared uid as one identity;
        // blocking "this app" would silently block the others too, and its
        // quota is their combined usage. Never an independent block.
        if (others.isNotEmpty()) return Capability(false, "shared-uid", others)
        if (pkg in exempt) return Capability(false, "exempt")
        if (degraded) return Capability(false, "store-degraded")
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return Capability(false, "android-too-old")
        val scope = liveScope() ?: return Capability(false, "vpn-off")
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

    /// Per-rule usage from the ONE primary source (docs/data-manager.md §2).
    /// NetworkStats with Usage Access; otherwise, for «any network» rules
    /// only, the tunnel meter as a LOWER BOUND — and only while Traffic
    /// Analytics really records (a switched-off meter is "analytics-off",
    /// never a measurement of zero). Every failure is UNMEASURED with its
    /// reason; nothing unmeasured can block.
    internal fun measure(
        rules: List<QuotaRule>,
        uids: Map<String, Int?>,
        access: Boolean,
        now: Long,
        tz: TimeZone,
        netstats: (Window) -> Map<Int, UsageSource.NetBytes>?,
        analyticsOn: () -> Boolean,
        tunnelTotals: (Window) -> Map<String, LongArray>?,
        tunnelKey: (Int) -> String,
        meter: ((Int, QuotaRule, Window) -> LongArray?)? = null,
    ): Map<String, Usage> {
        val perWindow = HashMap<Window, Map<Int, UsageSource.NetBytes>?>()
        val tunnelWin = HashMap<Window, Map<String, LongArray>?>()
        val out = HashMap<String, Usage>()
        for (r in rules) {
            val uid = uids[r.app]
            if (uid == null) { out[r.id] = Usage.unmeasured("not-installed"); continue }
            val w = r.counted(Periods.window(r, now, tz))
            out[r.id] = when {
                access -> {
                    val m = perWindow.getOrPut(w) { netstats(w) }
                    if (m == null) Usage.unmeasured("netstats-error")
                    else m[uid].let { nb -> Usage(nb?.up(r.net) ?: 0L, nb?.down(r.net) ?: 0L, "netstats") }
                }
                // owner round 2: Aethone's own per-app, per-network meter
                // (AppMeter) — Mobile / Wi-Fi / Roaming limits work without
                // Usage Access for apps in the tunnel (a lower bound: TCP
                // payload in the tunnel only)
                meter != null -> meter(uid, r, w)?.let { v -> Usage(v[1], v[0], "meter", lowerBound = true) }
                    ?: Usage.unmeasured("tunnel-error")
                r.net != NetScope.ANY -> Usage.unmeasured("no-usage-access")
                !analyticsOn() -> Usage.unmeasured("analytics-off")
                else -> {
                    val m = tunnelWin.getOrPut(w) { tunnelTotals(w) }
                    if (m == null) Usage.unmeasured("tunnel-error")
                    else m[tunnelKey(uid)].let { v -> Usage(v?.get(0) ?: 0L, v?.get(1) ?: 0L, "tunnel", lowerBound = true) }
                }
            }
        }
        return out
    }

    /// One full pass. Synchronous; called on the guard thread, the alarm
    /// thread or the channel's I/O thread (serialized by [evalLock]).
    /// Returns the UI state document. Fail-safe: a pass that throws leaves
    /// NO block behind (the block set is cleared) and the UI says why.
    fun evaluate(context: Context, reason: String): JSONObject = synchronized(evalLock) {
        try {
            evaluateLocked(context, reason).also { lastError = null }
        } catch (t: Throwable) {
            blockSet = BlockSet.EMPTY
            lastError = t.javaClass.simpleName
            Log.e(TAG, "evaluation failed; enforcement cleared (fail-open)", t)
            throw t
        }
    }

    private fun evaluateLocked(context: Context, reason: String): JSONObject {
        val t0 = System.nanoTime()
        val ctx = context.applicationContext
        init(ctx)
        val s = session.get()
        val gen = netGeneration.get()
        val bytesAtStart = AethoneVpnService.tunnelBytes()
        val store = ConfigStore.get(ctx)
        val cfg = store.read()
        val now = now()
        val tz = TimeZone.getDefault()
        val access = UsageSource.hasUsageAccess(ctx)
        val pm = ctx.packageManager
        val events = ArrayList<HistoryStore.Event>()
        // the permission-free whole-phone mobile counter (MobileCounter.kt)
        runCatching { MobileCounter.sample(ctx, now, tz) }

        // --- usage, one NetworkStats query per distinct window -------------
        val uids = cfg.rules.map { it.app }.distinct().associateWith { uidFor(pm, it) }
        val since = AppMeter.takeSince()
        runCatching { AppMeter.flush(ctx) }
        val measured = measure(
            cfg.rules, uids, access, now, tz,
            netstats = { w -> UsageSource.perUid(ctx, w) },
            analyticsOn = { TrafficMeter.recordingEnabled(ctx) },
            tunnelTotals = { w -> try { TrafficStore.get(ctx).appTotals(w.start, w.end) } catch (t: Throwable) { null } },
            tunnelKey = { uid -> try { pm.getPackagesForUid(uid)?.minOrNull() } catch (_: Exception) { null } ?: "uid:${uid % 100_000}" },
            meter = { uid, r, w ->
                runCatching {
                    if (r.countFrom > 0 && w.start == r.countFrom) {
                        // the meter keeps whole days: the first day starts at
                        // what that day had already used when counting began
                        val v = AppMeter.usage(ctx, uid, r.net, Window(Periods.day(w.start, tz).start, w.end))
                        longArrayOf((v[0] - r.baseRx).coerceAtLeast(0), (v[1] - r.baseTx).coerceAtLeast(0))
                    } else {
                        AppMeter.usage(ctx, uid, r.net, w)
                    }
                }.getOrNull()
            },
        )
        // NetworkStats lags behind the platform poll: the bytes the meter
        // saw since the previous pass are added to that pass's figure, and
        // the larger of the two counts — never a double count (only bytes
        // after the previous pass are added), and an alert / block comes
        // on time instead of one platform poll later.
        val usage = HashMap(measured)
        for (r in cfg.rules) {
            val u = measured[r.id] ?: continue
            if (u.source != "netstats") { lastEstimate.remove(r.id); continue }
            val w = r.counted(Periods.window(r, now, tz))
            val prev = lastEstimate[r.id]?.takeIf { it.first == w.start }?.second
            val uid = uids[r.app]
            val est = if (prev != null && uid != null) prev + AppMeter.since(since[uid], r.net) else 0L
            val best = if (est > u.total) u.copy(down = u.down + (est - u.total)) else u
            usage[r.id] = best
            lastEstimate[r.id] = w.start to best.total
        }
        lastEstimate.keys.retainAll(cfg.rules.map { it.id }.toSet())

        // --- global budgets (device totals; the same single source) ---------
        val budgetRules = cfg.budgets.filter { it.enabled && it.limitBytes > 0 && it.net in setOf(NetScope.MOBILE, NetScope.WIFI) }.map {
            QuotaRule("budget:${it.net.name}", "*", it.limitBytes, PeriodKind.BILLING, it.net, OverAction.NOTIFY, true, it.startDay, thresholds = it.thresholds)
        }
        val budgetUsage = HashMap<String, Usage>()
        val deviceByWindow = HashMap<Window, UsageSource.NetBytes?>()
        for (b in budgetRules) {
            val conf = cfg.budgets.first { "budget:${it.net.name}" == b.id }
            // owner round 2: only what was used after the plan was added
            val w = conf.counted(Periods.window(b, now, tz))
            if (!access) {
                // no Usage Access: the Mobile plan still works from the
                // system's own mobile-interface counters (no permission).
                // The counter keeps whole days: the plan's first day starts
                // at the bytes that day had already used when it was added.
                val m = if (b.net == NetScope.MOBILE) runCatching {
                    if (w.start == conf.since) {
                        val d = Periods.day(conf.since, tz).start
                        MobileCounter.usage(ctx, Window(d, w.end))?.let { v ->
                            longArrayOf((v[0] - conf.sinceRx).coerceAtLeast(0), (v[1] - conf.sinceTx).coerceAtLeast(0))
                        }
                    } else {
                        MobileCounter.usage(ctx, w)
                    }
                }.getOrNull() else null
                budgetUsage[b.id] = if (m != null) Usage(m[1], m[0], "counter") else Usage.unmeasured("no-usage-access")
                continue
            }
            val nb = deviceByWindow.getOrPut(w) { UsageSource.device(ctx, w) }
            budgetUsage[b.id] = if (nb == null) Usage.unmeasured("netstats-error") else Usage(nb.up(b.net), nb.down(b.net), "netstats")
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
        // the live callback value while it runs; otherwise a FRESH read on
        // every pass (never a value left over from an earlier session)
        val netNow = if (netCallback != null) currentNet ?: readNet(ctx) else readNet(ctx)
        val res = QuotaEvaluator.evaluate(
            cfg.rules, usage, cfg.grants, cfg.alertLog,
            { app -> caps.getOrPut(app) { capability(ctx, app, cfg.exempt, degraded, critical) } },
            resolved.profile, netNow, now, tz,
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
        val boundary = GuardSchedule.nextBoundary(cfg.rules, cfg.budgets, cfg.grants, cfg.saver, now, tz)
        val scopeByUid = HashMap<Int, MutableSet<NetScope>>()
        for ((app, sc) in res.blockScopes) {
            val uid = uids[app] ?: continue
            scopeByUid.getOrPut(uid) { HashSet() } += sc
        }
        val routedNow = tunnelUp && liveScope()?.routed == true
        val wantArmed = routedNow && cfg.rules.any { it.enabled && it.action == OverAction.BLOCK }
        val nextSet = if (wantArmed) BlockSet(scopeByUid, boundary ?: Long.MAX_VALUE) else BlockSet.EMPTY
        // owner round 2: bytes each app may still move before its next alert
        // threshold or its limit (Notify rules too). Armed into the per-app
        // meter (an evaluation the instant an app crosses) and the smallest
        // one is the tunnel-counter gate of the loop.
        val trig = HashMap<Int, MutableList<Pair<NetScope, Long>>>()
        for (st in res.statuses) {
            val r = st.rule
            if (!r.enabled || st.blocking || st.effLimit <= 0) continue
            if (st.state !in setOf(QuotaEvaluator.State.OK, QuotaEvaluator.State.WARN, QuotaEvaluator.State.NEAR, QuotaEvaluator.State.OVER)) continue
            val uid = uids[r.app] ?: continue
            val marks = (r.thresholds + if (r.action == OverAction.BLOCK) listOf(100) else emptyList()).distinct()
            val next = marks.map { t -> st.effLimit * t / 100 }.filter { it > st.used }.minOrNull()
                // over 100 % on a Block rule that is not blocking yet (other
                // network): nothing to wait for in bytes
                ?: continue
            trig.getOrPut(uid) { ArrayList() } += r.net to (next - st.used).coerceAtLeast(1)
        }
        AppMeter.arm(trig)
        headroom = trig.values.flatten().minOfOrNull { it.second }
        nearLimit = res.statuses.any { it.rule.action == OverAction.BLOCK && !it.blocking && it.percent >= 90.0 && it.state == QuotaEvaluator.State.NEAR }
        nextBoundary = boundary
        // publish into THIS tunnel session only (a reconnect / stop that
        // happened during the pass owns the runtime state now)
        publish(ctx, s, wantArmed, nextSet, cfg, fromLoop = reason == "tunnel")
        if (gen != netGeneration.get()) requestEvaluate(ctx, "network-raced")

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
        if (events.isNotEmpty()) runCatching { HistoryStore.get(ctx).add(events, now) }.onFailure { Log.w(TAG, "history write failed", it) }

        // --- UI state ---------------------------------------------------------
        val out = JSONObject()
        out.put("now", now).put("reason", reason)
        out.put("usageAccess", access)
        out.put("usageRestricted", !access && UsageSource.restrictedSettings(ctx))
        out.put("notifications", notificationsOn(ctx))
        out.put("mobileCounter", MobileCounter.supported())
        out.put("analytics", TrafficMeter.recordingEnabled(ctx))
        out.put("sdk", Build.VERSION.SDK_INT)
        out.put("degraded", store.degraded ?: JSONObject.NULL)
        out.put("profile", JSONObject().put("id", resolved.profile.id).put("reason", resolved.reason)
            .put("scalePct", resolved.profile.scalePct).put("enforce", resolved.profile.enforce))
        val ts: AethoneVpnService.Companion.TunnelScope? = liveScope()
        out.put("tunnel", JSONObject().put("up", tunnelUp && ts != null).put("routed", ts?.routed == true)
            .put("appMode", ts?.appMode ?: "off").put("armed", armed)
            .put("net", netNow?.name ?: JSONObject.NULL)
            .put("refusedFlows", refusedFlows.get()).put("abortedFlows", abortedFlows.get())
            .put("unresolvedOpenFlows", if (armed && !blockSet.isEmpty) unresolvedOpenFlows.get() else 0L)
            .put("error", lastError ?: JSONObject.NULL))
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
        lastFullAt = now
        lastFullTunnelBytes = bytesAtStart
        evalCount.incrementAndGet()
        out.put("perf", JSONObject().put("evalMs", lastEvalMs).put("evals", evalCount.get())
            .put("netstatsQueries", UsageSource.queryCount.get()).put("ticks", ticks.get()).put("gatedSkips", gatedSkips.get()))
        lastState = out
        return out
    }

    /// Installs the result of a pass as the runtime state, if the tunnel
    /// session did not change meanwhile; revalidates the open flows of every
    /// app that became blocked on the current network; starts / stops the
    /// loop and the network callback to match the configuration.
    @Synchronized
    private fun publish(ctx: Context, s: Long, wantArmed: Boolean, next: BlockSet, cfg: ConfigStore.Config, fromLoop: Boolean) {
        if (s != session.get()) return
        val before = blockSet
        armed = wantArmed
        blockSet = next
        if (next.isEmpty) unresolvedOpenFlows.set(0)
        if (!wantArmed) flows.clear()
        anyEnabled = cfg.rules.any { it.enabled } || cfg.budgets.any { it.enabled }
        if (tunnelUp) {
            syncMeter(ctx, liveScope()?.routed == true && cfg.rules.any { it.enabled })
            // the meter books bytes per network, so it needs the live one too
            if (wantArmed || AppMeter.active) registerNet(ctx) else unregisterNet()
            // the loop's own tick schedules its successor; any other pass
            // (UI, edit, network) re-plans it from the state it just made —
            // one future at most, never a second loop
            if (!fromLoop) {
                val pm = ctx.getSystemService(Context.POWER_SERVICE) as? PowerManager
                val base = GuardSchedule.cadence(tunnelUp, anyEnabled, wantArmed, nearLimit, pm?.isInteractive != false)
                val d = GuardSchedule.nextDelay(base, nextBoundary, now())
                if (d != null) reschedule(d) else { loop?.cancel(false); loop = null }
            }
        }
        if (wantArmed && next.addedSince(before, currentNet, now()).isNotEmpty()) {
            // abort the open flows of newly blocked apps (off this thread's
            // lock: the call only bumps zeptun's epoch, workers do the rest)
            executor().execute { if (s == session.get() && armed) requestRevalidation() }
        }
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
            .put("unmeasured", s.unmeasuredReason ?: JSONObject.NULL)
            .put("lowerBound", s.lowerBound)
            .put("candidate", s.blockCandidate)
            .put("sharedWith", JSONArray(cap?.sharedWith ?: emptyList<String>()))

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
            runCatching { if (nm.getNotificationChannel(OLD_CHANNEL_ID) != null) nm.deleteNotificationChannel(OLD_CHANNEL_ID) }
            // IMPORTANCE_HIGH = heads-up banner over whatever is on screen,
            // with sound / vibration, so a limit or a block is never missed
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, strings["channelName"] ?: "Data limits", NotificationManager.IMPORTANCE_HIGH).apply {
                    enableVibration(true)
                    lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
                },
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
            // heads-up on Android 7.x (no channels): high priority + sound /
            // vibration. NOT «only alert once»: the 75 % → 90 % → 100 %
            // alerts reuse one id per rule and each must pop up again.
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setShowWhen(true)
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

    /// Creates (or renames, in the app language) the alert channel ahead of
    /// the first alert, so it is listed in the system settings at once.
    fun ensureChannel(ctx: Context) {
        runCatching { channel(ctx, ConfigStore.get(ctx).read().strings) }
    }

    /// Whether a limit alert can reach the screen: app notifications on and
    /// the alert channel not muted by the user.
    fun notificationsOn(ctx: Context): Boolean = try {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        when {
            nm == null -> false
            Build.VERSION.SDK_INT >= 24 && !nm.areNotificationsEnabled() -> false
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O ->
                nm.getNotificationChannel(CHANNEL_ID)?.importance != NotificationManager.IMPORTANCE_NONE
            else -> true
        }
    } catch (_: Throwable) {
        true
    }

    fun state(): JSONObject? = lastState
}
