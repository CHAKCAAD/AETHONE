package com.chakcaad.aethone.net

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import android.util.Log
import java.net.Inet4Address
import java.net.Inet6Address
import java.security.MessageDigest

/**
 * Security Phase 1 (C + E) — the underlying-network sensor.
 *
 * One `registerDefaultNetworkCallback` owned by the VpnService for exactly
 * its lifetime (registered in onCreate, unregistered in onDestroy: no
 * ownerless callback, no cost while the app is idle). AETHONE's own UID is
 * always outside its TUN (disallowed, or implicitly outside an allow-list),
 * so the app's default network IS the physical network the cores ride.
 *
 * Raw material (addresses, gateways, DNS servers) never leaves this file:
 * Dart receives a transport class, flags, and an opaque per-process link
 * fingerprint that only says "the IP / gateway / DNS changed".
 *
 * Changes are coalesced for [SETTLE_MS] before one event is emitted — a
 * Wi-Fi association produces a burst of capability / link callbacks.
 */
class NetworkWatch(
    context: Context,
    private val onChange: (NetworkChange, NetworkSnapshot) -> Unit,
) {
    private val cm = context.getSystemService(ConnectivityManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val lock = Any()
    private var callback: ConnectivityManager.NetworkCallback? = null
    private var network: Network? = null
    private var caps: NetworkCapabilities? = null
    private var link: LinkProperties? = null
    private var emitted: NetworkSnapshot? = null
    private var pending = false

    @Volatile
    var current: NetworkSnapshot = NetworkSnapshot.NONE
        private set

    fun start() {
        synchronized(lock) {
            if (callback != null || cm == null) return
            val cb = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(n: Network) = update { network = n }
                override fun onCapabilitiesChanged(n: Network, c: NetworkCapabilities) =
                    update { network = n; caps = c }
                override fun onLinkPropertiesChanged(n: Network, l: LinkProperties) =
                    update { network = n; link = l }
                override fun onLost(n: Network) = update {
                    if (network == n) { network = null; caps = null; link = null }
                }
            }
            try {
                cm.registerDefaultNetworkCallback(cb, main)
                callback = cb
            } catch (t: Throwable) {
                // A process may hold at most 100 callbacks; never fatal.
                Log.w(TAG, "network watch unavailable", t)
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
        }
    }

    private fun update(block: () -> Unit) {
        synchronized(lock) {
            if (callback == null) return
            block()
            current = snapshot(network, caps, link)
            if (pending) return
            pending = true
        }
        main.postDelayed(::settle, SETTLE_MS)
    }

    private fun settle() {
        val change: NetworkChange
        val snap: NetworkSnapshot
        synchronized(lock) {
            pending = false
            if (callback == null) return
            snap = current
            change = NetworkChangeClassifier.classify(emitted, snap)
            emitted = snap
        }
        if (change != NetworkChange.NONE) {
            runCatching { onChange(change, snap) }
                .onFailure { Log.w(TAG, "network change handler failed", it) }
        }
    }

    companion object {
        private const val TAG = "AethoneNetWatch"
        const val SETTLE_MS = 1_500L

        private val salt: String = java.util.UUID.randomUUID().toString()

        fun snapshot(n: Network?, c: NetworkCapabilities?, l: LinkProperties?): NetworkSnapshot {
            if (n == null) return NetworkSnapshot.NONE
            val transport = when {
                c == null -> "unknown"
                c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                c.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
                c.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
                else -> "other"
            }
            val addrs = l?.linkAddresses?.map { it.address } ?: emptyList()
            val material = StringBuilder(salt)
            addrs.mapNotNull { it.hostAddress }.sorted().forEach { material.append("|a=").append(it) }
            l?.routes?.filter { it.isDefaultRoute }?.mapNotNull { it.gateway?.hostAddress }?.sorted()
                ?.forEach { material.append("|g=").append(it) }
            l?.dnsServers?.mapNotNull { it.hostAddress }?.sorted()?.forEach { material.append("|d=").append(it) }
            val digest = MessageDigest.getInstance("SHA-256").digest(material.toString().toByteArray())
            return NetworkSnapshot(
                handle = n.networkHandle,
                transport = transport,
                validated = c?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true,
                captive = c?.hasCapability(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL) == true,
                hasV4 = addrs.any { it is Inet4Address },
                hasV6 = addrs.any { it is Inet6Address && !it.isLinkLocalAddress },
                linkKey = digest.take(8).joinToString("") { "%02x".format(it) },
            )
        }
    }
}
