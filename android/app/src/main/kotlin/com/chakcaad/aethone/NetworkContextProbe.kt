package com.chakcaad.aethone

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.telephony.TelephonyManager
import java.net.Inet4Address
import java.net.Inet6Address
import java.security.MessageDigest
import java.security.SecureRandom

/**
 * IAPE (docs/iape.md) — a privacy-safe description of the UNDERLYING
 * network (never our own VPN), for the Auto engine's per-network learning.
 *
 * Returned to Dart: a coarse transport class, IPv4/IPv6 availability,
 * metered, and an OPAQUE id = first 16 hex of SHA-256(per-install random
 * salt ‖ network material). The material (default gateway, DNS servers,
 * search domain; for cellular the MCC/MNC operator code) never leaves this
 * file, no SSID/BSSID is read (no location permission is requested), and
 * the salt makes ids unlinkable across installs/devices.
 *
 * Read on demand only (once per connect) — no callbacks, no polling.
 */
object NetworkContextProbe {
    private const val PREFS = "aethone_iape"
    private const val SALT_KEY = "salt"

    fun read(context: Context): Map<String, Any?> {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return mapOf("transport" to "unknown")
        val net = underlying(cm) ?: return mapOf("transport" to "unknown")
        val caps = cm.getNetworkCapabilities(net)
        val lp = cm.getLinkProperties(net)
        val transport = when {
            caps == null -> "unknown"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
            else -> "other"
        }
        val addrs = lp?.linkAddresses?.map { it.address } ?: emptyList()
        val v4 = addrs.any { it is Inet4Address }
        val v6 = addrs.any { it is Inet6Address && !it.isLinkLocalAddress && !it.isSiteLocalAddress }
        val metered = caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) == false

        val material = StringBuilder(transport)
        if (transport == "cellular") {
            val tm = context.getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager
            material.append('|').append(tm?.networkOperator ?: "")
        } else {
            lp?.routes?.filter { it.isDefaultRoute }?.forEach {
                material.append("|gw=").append(it.gateway?.hostAddress ?: "")
            }
            lp?.dnsServers?.map { it.hostAddress }?.sorted()?.forEach {
                material.append("|dns=").append(it)
            }
            material.append("|dom=").append(lp?.domains ?: "")
        }
        // IAPE phase 2: an id needs real identifying material. Without a
        // gateway, a DNS server or an operator code (LinkProperties missing,
        // operator not yet known) every such network used to hash the same
        // constant ("wifi|dom=") and share ONE learned bucket. Identity
        // uncertain → no id → Dart falls back to the network class.
        val identified = if (transport == "cellular") {
            material.length > transport.length + 1
        } else {
            Regex("\\|(gw|dns)=[^|]+").containsMatchIn(material)
        }
        val id = if (identified) hash(context, material.toString()) else null
        return mapOf(
            "transport" to transport,
            "id" to id,
            "ipv4" to v4,
            "ipv6" to v6,
            "metered" to metered,
        )
    }

    /** The default network, or — while our VPN is the default — the first
     *  non-VPN internet network (Wi-Fi preferred). */
    private fun underlying(cm: ConnectivityManager): Network? {
        val active = cm.activeNetwork
        val activeCaps = active?.let { cm.getNetworkCapabilities(it) }
        if (active != null && activeCaps != null &&
            !activeCaps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
        ) {
            return active
        }
        @Suppress("DEPRECATION")
        val all = cm.allNetworks.filter { n ->
            val c = cm.getNetworkCapabilities(n) ?: return@filter false
            !c.hasTransport(NetworkCapabilities.TRANSPORT_VPN) &&
                c.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        }
        return all.firstOrNull {
            cm.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
        } ?: all.firstOrNull()
    }

    private fun hash(context: Context, material: String): String {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        var salt = prefs.getString(SALT_KEY, null)
        if (salt == null) {
            val b = ByteArray(16).also { SecureRandom().nextBytes(it) }
            salt = b.joinToString("") { "%02x".format(it) }
            prefs.edit().putString(SALT_KEY, salt).apply()
        }
        val d = MessageDigest.getInstance("SHA-256").digest((salt + material).toByteArray())
        return d.take(8).joinToString("") { "%02x".format(it) }
    }
}
