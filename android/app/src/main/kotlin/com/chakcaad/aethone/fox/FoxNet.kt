package com.chakcaad.aethone.fox

import android.app.ActivityManager
import android.app.usage.UsageStatsManager
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkInfo
import android.os.Build
import android.os.PowerManager
import android.os.Process
import java.io.IOException
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.net.URL
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/// What the APP'S OWN UID sees of the network (P1.3). Collected inside the
/// app process by [FoxNetDiag]; judged by the pure [FoxNetVerdict]. Nothing
/// here changes routing: no bindProcessToNetwork, no proxy, no pinned IPs.
data class FoxNetFacts(
    val hasDefaultNetwork: Boolean,
    val transports: List<String> = emptyList(),
    val defaultIsVpn: Boolean = false,
    /// The default network is a VPN established by THIS app (it should never
    /// be: AethoneVpnService always excludes the app's own package).
    val defaultIsOwnVpn: Boolean = false,
    val hasInternet: Boolean = false,
    val validated: Boolean = false,
    /// Network access of this UID blocked by the system (public callback
    /// onBlockedStatusChanged, API 29+), null when unknown.
    val uidBlocked: Boolean? = null,
    /// Legacy NetworkInfo.DetailedState == BLOCKED for this UID.
    val legacyBlocked: Boolean = false,
    /// ConnectivityManager.getRestrictBackgroundStatus: 1 disabled, 2 whitelisted, 3 enabled.
    val restrictBackground: Int? = null,
    /// ActivityManager importance of this process (100 = foreground).
    val importance: Int? = null,
    val standbyBucket: Int? = null,
    val powerSave: Boolean? = null,
    val deviceIdle: Boolean? = null,
    val proxy: String? = null,
    /// Resolution of the host through the process default resolver.
    val dns: List<String> = emptyList(),
    val dnsError: String? = null,
    /// TCP 443 to the first resolved v4 / v6 address: "ok" or "<KIND>: msg".
    val tcp4: String? = null,
    val tcp6: String? = null,
    /// Real FoxCoreDownloader fetch of the signed manifest: "ok <n> bytes" or "<KIND>: msg".
    val https: String? = null,
    val redirectHosts: List<String> = emptyList(),
) {
    fun toMap(): Map<String, Any?> = linkedMapOf(
        "default_network" to hasDefaultNetwork, "transports" to transports, "default_is_vpn" to defaultIsVpn,
        "default_is_own_vpn" to defaultIsOwnVpn, "internet" to hasInternet, "validated" to validated,
        "uid_blocked" to uidBlocked, "legacy_blocked" to legacyBlocked, "restrict_background" to restrictBackground?.toLong(),
        "importance" to importance?.toLong(), "standby_bucket" to standbyBucket?.toLong(), "power_save" to powerSave,
        "device_idle" to deviceIdle, "proxy" to proxy, "dns" to dns, "dns_error" to dnsError,
        "tcp4" to tcp4, "tcp6" to tcp6, "https" to https, "redirect_hosts" to redirectHosts,
    )
}

object FoxNetVerdict {
    const val OK = "OK"
    const val NO_NETWORK = "NO_DEFAULT_NETWORK"
    const val UID_BLOCKED = "UID_NETWORK_BLOCKED"
    const val OWN_VPN = "DEFAULT_IS_OWN_VPN"
    const val DNS = "DNS_FAILED"
    const val TCP = "TCP_FAILED"
    const val HTTPS = "HTTPS_FAILED"

    private const val IMPORTANCE_FOREGROUND_SERVICE = 125

    /// First stage that failed, with the system state that explains it.
    /// A blocked UID is named even when DNS is what failed: on Android a
    /// blocked UID gets EAI_NODATA ("No address associated with hostname")
    /// from the resolver, i.e. a DNS-looking error with a non-DNS cause.
    /// P1.4: a blocked UID is checked FIRST: Android hides the default
    /// network from a blocked UID (activeNetwork == null), so device A12b
    /// showed NO_DEFAULT_NETWORK and uid_blocked=true together; the cause is
    /// the block.
    fun of(f: FoxNetFacts): String = when {
        f.uidBlocked == true || f.legacyBlocked -> UID_BLOCKED
        !f.hasDefaultNetwork -> NO_NETWORK
        f.defaultIsOwnVpn -> OWN_VPN
        f.dnsError != null || f.dns.isEmpty() -> DNS
        f.tcp4 != "ok" && f.tcp6 != "ok" -> TCP
        f.https?.startsWith("ok") != true -> HTTPS
        else -> OK
    }

    /// Why the system may be blocking this UID, from public signals only.
    fun hints(f: FoxNetFacts): List<String> = buildList {
        if (f.restrictBackground == 3) add("data saver on (restrict background)")
        f.importance?.let { if (it > IMPORTANCE_FOREGROUND_SERVICE) add("app process not foreground (importance $it)") }
        f.standbyBucket?.let { if (it >= 40) add("app standby bucket $it (rare/restricted)") }
        if (f.powerSave == true) add("battery saver on")
        if (f.deviceIdle == true) add("device idle (doze)")
        if (f.proxy != null) add("proxy configured: ${f.proxy}")
        if (f.defaultIsVpn && !f.defaultIsOwnVpn) add("default network is another app's VPN")
    }
}

/// P1.4 pre-request gate of [FoxCoreDownloader]: answers NO_NETWORK /
/// UID_BLOCKED from system state, or null to go ahead. Pure decision in
/// [judge]; Android facts from [android].
fun interface FoxNetGate {
    fun check(): FoxDownloadException?

    companion object {
        fun judge(hasDefaultNetwork: Boolean, uidBlocked: Boolean?, importance: Int?, standbyBucket: Int?): FoxDownloadException? {
            val ctx = listOfNotNull(importance?.let { "importance=$it" }, standbyBucket?.let { "standby_bucket=$it" }).joinToString(" ")
            return when {
                uidBlocked == true -> FoxDownloadException(
                    FoxDownloadException.Kind.UID_BLOCKED,
                    "UID_BLOCKED: the system blocks this app's network ($ctx); run the download while the app is in the foreground or from a network job",
                )
                !hasDefaultNetwork -> FoxDownloadException(FoxDownloadException.Kind.NO_NETWORK, "NO_NETWORK: no default network for this app ($ctx)")
                else -> null
            }
        }

        fun android(ctx: Context): FoxNetGate = FoxNetGate {
            val cm = ctx.getSystemService(ConnectivityManager::class.java)
            val imp = runCatching { ActivityManager.RunningAppProcessInfo().also { ActivityManager.getMyMemoryState(it) }.importance }.getOrNull()
            val bucket = if (Build.VERSION.SDK_INT >= 28) runCatching { ctx.getSystemService(UsageStatsManager::class.java)?.appStandbyBucket }.getOrNull() else null
            judge(cm?.activeNetwork != null, FoxNetDiag.blockedNow(cm), imp, bucket)
        }
    }
}

/// Android collector: runs in the app process (debug netdiag + downloader
/// error reports). Blocking; never on the main thread.
object FoxNetDiag {
    fun collect(ctx: Context, host: String = "github.com", httpsUrl: String? = null, timeoutMs: Int = 5_000): FoxNetFacts {
        val cm = ctx.getSystemService(ConnectivityManager::class.java)
        val net: Network? = cm?.activeNetwork
        val caps = net?.let { runCatching { cm.getNetworkCapabilities(it) }.getOrNull() }
        val transports = buildList {
            if (caps != null) {
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) add("wifi")
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) add("cellular")
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) add("ethernet")
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) add("vpn")
            }
        }
        val isVpn = caps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
        val ownVpn = isVpn && Build.VERSION.SDK_INT >= 29 && caps?.ownerUid == Process.myUid()
        @Suppress("DEPRECATION")
        val legacyBlocked = runCatching { cm?.activeNetworkInfo?.detailedState == NetworkInfo.DetailedState.BLOCKED }.getOrDefault(false)
        val importance = runCatching { ActivityManager.RunningAppProcessInfo().also { ActivityManager.getMyMemoryState(it) }.importance }.getOrNull()
        val bucket = if (Build.VERSION.SDK_INT >= 28) runCatching { ctx.getSystemService(UsageStatsManager::class.java)?.appStandbyBucket }.getOrNull() else null
        val pm = ctx.getSystemService(PowerManager::class.java)
        val proxy = listOfNotNull(
            runCatching { cm?.defaultProxy?.let { "${it.host}:${it.port}" } }.getOrNull(),
            System.getProperty("https.proxyHost")?.let { "https.proxyHost=$it" },
            System.getProperty("socksProxyHost")?.let { "socksProxyHost=$it" },
        ).joinToString(", ").ifEmpty { null }

        var dns = emptyList<InetAddress>()
        var dnsError: String? = null
        try {
            dns = InetAddress.getAllByName(host).toList()
        } catch (e: IOException) {
            dnsError = "${e.javaClass.simpleName}: ${e.message}"
        }
        fun tcp(a: InetAddress?): String? = a?.let {
            try {
                Socket().use { s -> s.connect(InetSocketAddress(it, 443), timeoutMs) }
                "ok"
            } catch (e: IOException) {
                FoxDownloadException.ofConnect(e, URL("https://$host/")).let { x -> "${x.kind}: ${e.message}" }
            }
        }
        var https: String? = null
        var chain = emptyList<String>()
        if (httpsUrl != null) {
            val d = FoxCoreDownloader(maxAttempts = 1)
            https = try {
                "ok ${d.fetchSmall(httpsUrl, FoxManifestVerifier.MAX_MANIFEST_BYTES).size} bytes"
            } catch (e: FoxDownloadException) {
                "${e.kind}: ${e.message}"
            }
            chain = d.lastChain
        }
        return FoxNetFacts(
            hasDefaultNetwork = net != null,
            transports = transports,
            defaultIsVpn = isVpn,
            defaultIsOwnVpn = ownVpn,
            hasInternet = caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true,
            validated = caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true,
            uidBlocked = blockedNow(cm),
            legacyBlocked = legacyBlocked,
            restrictBackground = runCatching { cm?.restrictBackgroundStatus }.getOrNull(),
            importance = importance,
            standbyBucket = bucket,
            powerSave = runCatching { pm?.isPowerSaveMode }.getOrNull(),
            deviceIdle = runCatching { pm?.isDeviceIdleMode }.getOrNull(),
            proxy = proxy,
            dns = dns.map { it.hostAddress ?: "?" },
            dnsError = dnsError,
            tcp4 = tcp(dns.firstOrNull { it is Inet4Address }),
            tcp6 = tcp(dns.firstOrNull { it is Inet6Address }),
            https = https,
            redirectHosts = chain,
        )
    }

    /// The system calls onBlockedStatusChanged right after registration with
    /// the current state of the default network for this UID.
    internal fun blockedNow(cm: ConnectivityManager?): Boolean? {
        if (cm == null || Build.VERSION.SDK_INT < 29) return null
        val latch = CountDownLatch(1)
        var blocked: Boolean? = null
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onBlockedStatusChanged(network: Network, b: Boolean) {
                blocked = b
                latch.countDown()
            }
        }
        return try {
            cm.registerDefaultNetworkCallback(cb)
            latch.await(1_500, TimeUnit.MILLISECONDS)
            blocked
        } catch (_: RuntimeException) {
            null
        } finally {
            runCatching { cm.unregisterNetworkCallback(cb) }
        }
    }
}
