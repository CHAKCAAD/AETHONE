package com.chakcaad.aethone.fox

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.security.MessageDigest
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/// M4.3 Workstream B, audit G-4 (docs/FOX-NETWORK.md §G-4) — following the
/// underlying network with a running guardian session.
///
/// The Fox core's upstream (HTTP/2 or HTTP/1.1 CONNECT sessions to a
/// Mozilla proxy) rides the app uid's default network directly (the uid is
/// outside the TUN). When that network is replaced (Wi-Fi ↔ mobile) or its
/// addressing changes, those sockets are dead or half-dead; the core's
/// `FoxRefresh({"network_changed":true})` opens a new upstream session with
/// the current pass (CORE-API-2 §5) without dropping the SOCKS listener or
/// the TUN. Without it the first flows after a switch wait for the old
/// session's timeouts.

enum class FoxNetAction { NONE, REFRESH, RESTART, WAIT }

data class FoxNetDecision(val action: FoxNetAction, val reason: String)

/// The pure decision. One instance per running guardian session.
class FoxNetworkPolicy(
    private val pref: FoxDnsPreference = FoxDnsPreference.AUTO,
    private val memory: FoxDnsMemory? = null,
    /// A second same-network refresh inside this window is coalesced
    /// (link-property bursts after a handover). A network SWITCH always acts.
    private val minRefreshIntervalMs: Long = 5_000,
) {
    private var lastRefreshAt: Long = Long.MIN_VALUE / 2
    private var waiting = false

    /// [prev]: the last settled underlay this session saw (null = none yet);
    /// [running]: the DNS plan the session was STARTED with (null = no
    /// guardian session → nothing to do).
    fun onChange(prev: FoxUnderlay?, next: FoxUnderlay, running: FoxDnsPlan?, nowMs: Long): FoxNetDecision {
        if (running == null) return FoxNetDecision(FoxNetAction.NONE, "no-session")
        if (!next.present) {
            waiting = true
            return FoxNetDecision(FoxNetAction.WAIT, "lost")
        }
        val kind = when {
            prev == null || !prev.present -> "available"
            prev.handle != next.handle -> "switched"
            prev.families != next.families || prev.linkKey != next.linkKey ||
                prev.privateDnsActive != next.privateDnsActive -> "link-changed"
            !prev.validated && next.validated -> "validated"
            else -> null
        }
        if (kind == null) {
            if (waiting && next.validated) return act(FoxNetAction.REFRESH, "resumed", nowMs)
            return FoxNetDecision(FoxNetAction.NONE, "unchanged")
        }
        // A switch onto a network that is not validated yet (captive portal,
        // no internet) gets nothing now: a refresh would fail; the
        // "validated" change that follows triggers it.
        if (!next.validated) {
            waiting = true
            return FoxNetDecision(FoxNetAction.WAIT, "unvalidated")
        }
        // The `dns` list and `dns_system_fallback` are START-only fields
        // (FoxRefresh cannot change them). The DoH list is always dual-
        // family (FoxNetPlanner.DOH_DUAL), so only a fallback the new network
        // NEEDS and the running session lacks forces a restart (e.g. Wi-Fi
        // IPv4 → mobile IPv6-only without CLAT, or DoH proven blocked here).
        val wanted = FoxNetPlanner.dns(next, pref, memory?.dohFailed(next) ?: false)
        if (wanted.systemFallback && !running.systemFallback) {
            waiting = false
            lastRefreshAt = nowMs
            return FoxNetDecision(FoxNetAction.RESTART, "dns-fallback-needed:${wanted.reason}")
        }
        if (kind == "link-changed" && !waiting && nowMs - lastRefreshAt < minRefreshIntervalMs) {
            return FoxNetDecision(FoxNetAction.NONE, "coalesced")
        }
        return act(FoxNetAction.REFRESH, kind, nowMs)
    }

    private fun act(a: FoxNetAction, reason: String, nowMs: Long): FoxNetDecision {
        waiting = false
        lastRefreshAt = nowMs
        return FoxNetDecision(a, reason)
    }
}

/// Builds a [FoxUnderlay] from the platform objects. Raw addresses never
/// leave this function (only flags and an opaque per-process digest).
object FoxUnderlayProbe {
    private val salt: String = java.util.UUID.randomUUID().toString()

    internal fun isGlobalV6(a: InetAddress): Boolean =
        a is Inet6Address && !a.isLinkLocalAddress && !a.isLoopbackAddress && !a.isSiteLocalAddress &&
            !a.isAnyLocalAddress && (a.address[0].toInt() and 0xfe) != 0xfc // not ULA fc00::/7

    fun of(n: Network?, c: NetworkCapabilities?, l: LinkProperties?): FoxUnderlay {
        if (n == null) return FoxUnderlay.NONE
        val transport = when {
            c == null -> "unknown"
            c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            c.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            c.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
            else -> "other"
        }
        val addrs = l?.linkAddresses?.map { it.address } ?: emptyList()
        // LinkProperties.getLinkAddresses() excludes the stacked CLAT link,
        // so a CLAT v4 address never counts as native IPv4. The public
        // signal for 464XLAT is the NAT64 prefix (API 30): Android starts
        // clatd on an IPv6-only network once it has one. Below API 30 the
        // prefix is unknowable here → clat=false → AUTO enables the system
        // fallback on such a network (the direction that still starts).
        val nat64 = if (Build.VERSION.SDK_INT >= 30) runCatching { l?.nat64Prefix != null }.getOrDefault(false) else false
        val privateDns = if (Build.VERSION.SDK_INT >= 28) runCatching { l?.isPrivateDnsActive == true }.getOrDefault(false) else false
        val material = StringBuilder(salt)
        addrs.mapNotNull { it.hostAddress }.sorted().forEach { material.append("|a=").append(it) }
        l?.routes?.filter { it.isDefaultRoute }?.mapNotNull { it.gateway?.hostAddress }?.sorted()
            ?.forEach { material.append("|g=").append(it) }
        l?.dnsServers?.mapNotNull { it.hostAddress }?.sorted()?.forEach { material.append("|d=").append(it) }
        material.append("|n64=").append(nat64)
        val digest = MessageDigest.getInstance("SHA-256").digest(material.toString().toByteArray())
        return FoxUnderlay(
            present = true,
            transport = transport,
            nativeV4 = addrs.any { it is Inet4Address },
            globalV6 = addrs.any(::isGlobalV6),
            clat = nat64,
            privateDnsActive = privateDns,
            validated = c?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true,
            handle = n.networkHandle,
            linkKey = digest.take(8).joinToString("") { "%02x".format(it) },
        )
    }

    /// One-shot read of the current default network (for the start config).
    fun current(ctx: Context): FoxUnderlay? {
        val cm = ctx.getSystemService(ConnectivityManager::class.java) ?: return null
        return runCatching {
            val n = cm.activeNetwork
            of(n, n?.let { cm.getNetworkCapabilities(it) }, n?.let { cm.getLinkProperties(it) })
        }.getOrNull()
    }
}

/// Android glue: one default-network callback for the life of ONE guardian
/// session (start() after a successful guardian START, stop() on STOP).
/// Settles bursts for [SETTLE_MS], asks [FoxNetworkPolicy], and hands the
/// decision to [onDecision] on a private worker thread (FoxCoreClient calls
/// block on IPC, never on the main thread). It changes nothing itself: the
/// session owner performs REFRESH (FoxRefreshRequest(networkChanged=true))
/// or RESTART. Lives in the main process, next to FoxCoreClient.
class FoxNetworkFollower(
    context: Context,
    private val policy: FoxNetworkPolicy,
    /// The DNS plan the running session was started with; null = no session.
    private val runningPlan: () -> FoxDnsPlan?,
    private val onDecision: (FoxNetDecision, FoxUnderlay) -> Unit,
) {
    private val cm = context.getSystemService(ConnectivityManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val lock = Any()
    private var callback: ConnectivityManager.NetworkCallback? = null
    private var network: Network? = null
    private var caps: NetworkCapabilities? = null
    private var link: LinkProperties? = null
    private var settled: FoxUnderlay? = null
    private var pending = false
    private var worker: ThreadPoolExecutor? = null
    @Volatile private var workerThread: Thread? = null

    /// [initial]: the underlay the session was started on (so the first
    /// callback burst, which replays the current network, is not taken for a
    /// change).
    fun start(initial: FoxUnderlay?) {
        synchronized(lock) {
            if (callback != null || cm == null) return
            settled = initial
            worker = ThreadPoolExecutor(1, 1, 0L, TimeUnit.MILLISECONDS, LinkedBlockingQueue()) { r ->
                Thread(r, "fox-netfollow").apply { isDaemon = true; workerThread = this }
            }
            val cb = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(n: Network) = update { network = n }
                override fun onCapabilitiesChanged(n: Network, c: NetworkCapabilities) = update { network = n; caps = c }
                override fun onLinkPropertiesChanged(n: Network, l: LinkProperties) = update { network = n; link = l }
                override fun onLost(n: Network) = update {
                    if (network == n) { network = null; caps = null; link = null }
                }
            }
            try {
                cm.registerDefaultNetworkCallback(cb, main)
                callback = cb
            } catch (t: Throwable) {
                Log.w(TAG, "fox network follow unavailable", t)
                worker?.shutdownNow(); worker = null
            }
        }
    }

    fun stop() {
        synchronized(lock) {
            val cb = callback ?: return
            callback = null
            runCatching { cm?.unregisterNetworkCallback(cb) }
            main.removeCallbacksAndMessages(null)
            pending = false
            // M4.3 sync: a RESTART decision stops this follower FROM its own
            // worker (engine.stop → session end). Interrupting that thread
            // would abort the START that follows; drop the queue, no interrupt.
            val w = worker
            worker = null
            if (w != null) {
                if (Thread.currentThread() === workerThread) { w.queue.clear(); w.shutdown() } else w.shutdownNow()
            }
        }
    }

    private fun update(block: () -> Unit) {
        synchronized(lock) {
            if (callback == null) return
            block()
            if (pending) return
            pending = true
        }
        main.postDelayed(::settle, SETTLE_MS)
    }

    private fun settle() {
        val prev: FoxUnderlay?
        val next: FoxUnderlay
        val w: ThreadPoolExecutor
        synchronized(lock) {
            pending = false
            if (callback == null) return
            prev = settled
            next = FoxUnderlayProbe.of(network, caps, link)
            settled = next
            w = worker ?: return
        }
        val d = policy.onChange(prev, next, runningPlan(), System.currentTimeMillis())
        if (d.action == FoxNetAction.NONE) return
        Log.i(TAG, "network ${prev?.families?.wire ?: "-"}/${prev?.transport ?: "-"} -> ${next.families.wire}/${next.transport}: ${d.action} (${d.reason})")
        runCatching { w.execute { runCatching { onDecision(d, next) }.onFailure { Log.w(TAG, "fox network decision failed", it) } } }
    }

    companion object {
        private const val TAG = "AethoneFoxNet"
        const val SETTLE_MS = 1_500L
    }
}
