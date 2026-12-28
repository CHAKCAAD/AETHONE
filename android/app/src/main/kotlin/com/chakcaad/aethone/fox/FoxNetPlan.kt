package com.chakcaad.aethone.fox

/// M4.3 Workstream B (docs/FOX-NETWORK.md) — the Fox core's CONTROL-PLANE
/// DNS, decided from the underlying network. Pure JVM.
///
/// What this resolver is for (CORE-API-2 §3 `guardian.dns`): only the names
/// the core dials ITSELF — FxA, Guardian, Remote Settings and the Mozilla
/// proxy host. Names of the apps' traffic never come here: zeptun answers
/// the apps' DNS locally with fake IPs and hands the NAME to the Fox SOCKS
/// listener (ATYP 0x03), which forwards it unresolved inside the CONNECT, so
/// Mozilla's exit resolves it.
///
/// Where these lookups go: the core runs in ":fox", which shares the app
/// uid. That uid is always outside AETHONE's TUN (TunPlan/AppScopePlanner:
/// disallowed, or implicitly outside an allow-list), so DoH sockets AND the
/// system resolver (Go's cgo resolver on Android → bionic → netd for this
/// uid) use the UNDERLYING network, never the tunnel. A system-resolver
/// fallback therefore discloses only the control-plane host names to the
/// local network's resolver — hosts whose TLS SNI the same network already
/// sees on the connections that follow (the Fox path does not use ECH). It
/// never carries an app's query.

/// Families of the underlying (physical) default network, as the app uid
/// sees it. Built from LinkProperties by [FoxUnderlayProbe] (Android) or
/// by hand in tests.
data class FoxUnderlay(
    /// false = no default network at all.
    val present: Boolean,
    /// "wifi" | "cellular" | "ethernet" | "other" | "unknown" | "none".
    val transport: String = "unknown",
    /// A native IPv4 address on the default network's own link.
    val nativeV4: Boolean = false,
    /// A global (non link-local, non ULA) IPv6 address.
    val globalV6: Boolean = false,
    /// 464XLAT: a stacked CLAT IPv4 link exists, or a NAT64 prefix was
    /// discovered (API 30 LinkProperties.nat64Prefix) — IPv4 literals are
    /// then reachable through translation.
    val clat: Boolean = false,
    /// Android Private DNS is ACTIVE on this network (opportunistic upgraded
    /// or strict): the system resolver itself speaks DNS-over-TLS.
    val privateDnsActive: Boolean = false,
    val validated: Boolean = false,
    /// Network.getNetworkHandle(); null when unknown. Identity only.
    val handle: Long? = null,
    /// Opaque fingerprint (addresses/routes/DNS); identity only, never raw.
    val linkKey: String = "",
) {
    val families: FoxFamilies get() = when {
        !present -> FoxFamilies.NONE
        nativeV4 && globalV6 -> FoxFamilies.DUAL
        nativeV4 -> FoxFamilies.V4_ONLY
        globalV6 && clat -> FoxFamilies.V6_ONLY_CLAT
        globalV6 -> FoxFamilies.V6_ONLY_NO_CLAT
        else -> FoxFamilies.UNKNOWN
    }

    /// IPv4 literals (the default DoH list) can be reached.
    val v4Reachable: Boolean get() = nativeV4 || clat

    companion object {
        val NONE = FoxUnderlay(present = false, transport = "none")
    }
}

enum class FoxFamilies(val wire: String) {
    NONE("none"),
    V4_ONLY("v4"),
    DUAL("dual"),
    V6_ONLY_CLAT("v6-clat"),
    V6_ONLY_NO_CLAT("v6-only"),
    /// present but no usable address seen (link properties not delivered yet).
    UNKNOWN("unknown"),
}

/// The user's (or a later setting's) choice. No UI exists yet; AUTO is the
/// default every caller gets.
enum class FoxDnsPreference {
    /// Encrypted DoH first; the system resolver only where DoH cannot work
    /// (see [FoxNetPlanner.dns]).
    AUTO,

    /// DoH only, never the system resolver — may fail to start on an
    /// IPv6-only network without CLAT whose IPv6 DoH is blocked.
    ENCRYPTED_ONLY,

    /// Always allow the system resolver as a fallback (the core still asks
    /// DoH first and ignores a block-page answer while DoH works).
    ALLOW_SYSTEM,
}

/// What goes into `guardian.dns` / `guardian.dns_system_fallback`.
data class FoxDnsPlan(
    val dns: List<String>,
    val systemFallback: Boolean,
    /// Machine-readable reason, for logs/diagnostics (no addresses in it).
    val reason: String,
    /// Non-null when the plan is known to be likely to fail on this network.
    val warning: String? = null,
)

object FoxNetPlanner {
    /// Upstream's "Automatic" DoH list (core aethonebridge.DefaultDNS) —
    /// IPv4 literals.
    val DOH_V4 = listOf(
        "https://1.1.1.1/dns-query",
        "https://8.8.8.8/dns-query",
        "https://9.9.9.9/dns-query",
    )

    /// The same three operators by IPv6 literal. Each operator's TLS
    /// certificate lists these addresses as IP SANs (checked 2026-12-28:
    /// 2606:4700:4700::1111, 2001:4860:4860::8888, 2620:fe::fe), so the
    /// core's certificate check passes on the literal.
    val DOH_V6 = listOf(
        "https://[2606:4700:4700::1111]/dns-query",
        "https://[2001:4860:4860::8888]/dns-query",
        "https://[2620:fe::fe]/dns-query",
    )

    /// Always both families. The core races every server at once and takes
    /// the first answer, so an unreachable family costs nothing but a fast
    /// ENETUNREACH, and the list stays valid when the network changes under
    /// a running session (Wi-Fi v4-only ↔ mobile v6-only): the `dns` field
    /// cannot be changed by FoxRefresh, only by a restart.
    val DOH_DUAL: List<String> = DOH_V4 + DOH_V6

    const val REASON_ENCRYPTED = "doh"
    const val REASON_V6_NO_CLAT = "v6-only-no-clat"
    const val REASON_PRIVATE_DNS = "private-dns"
    const val REASON_DOH_FAILED = "doh-failed-here"
    const val REASON_USER_ALLOW = "user-allow-system"
    const val REASON_USER_ENCRYPTED = "user-encrypted-only"
    const val REASON_NO_NETWORK = "no-network"
    const val WARN_V6_NO_FALLBACK = "v6-only-no-clat-without-system-fallback"

    /// The control-plane DNS for a start on [net].
    ///
    /// AUTO turns the system fallback on ONLY where encrypted DNS is known or
    /// expected not to work, or where the system resolver is itself
    /// encrypted:
    ///  * IPv6-only without CLAT: the IPv4 DoH literals are unreachable and
    ///    the IPv6 ones are the only encrypted path (a network that blocks
    ///    them would otherwise leave Fox unable to start);
    ///  * Android Private DNS active: the "system" path is DoT already;
    ///  * [dohFailedHere]: a previous start/refresh on THIS network failed
    ///    resolving with DoH (see [FoxDnsMemory]).
    /// Everywhere else (IPv4-only, dual-stack, IPv6-only with CLAT) DoH is
    /// reachable and the plaintext system resolver stays off: no disclosure
    /// of Mozilla host names to the local resolver, no poisoned answers.
    fun dns(net: FoxUnderlay?, pref: FoxDnsPreference = FoxDnsPreference.AUTO, dohFailedHere: Boolean = false): FoxDnsPlan {
        val noClat = net?.families == FoxFamilies.V6_ONLY_NO_CLAT
        return when (pref) {
            FoxDnsPreference.ALLOW_SYSTEM -> FoxDnsPlan(DOH_DUAL, true, REASON_USER_ALLOW)
            FoxDnsPreference.ENCRYPTED_ONLY -> FoxDnsPlan(
                DOH_DUAL, false, REASON_USER_ENCRYPTED,
                warning = if (noClat) WARN_V6_NO_FALLBACK else null,
            )
            FoxDnsPreference.AUTO -> when {
                net == null || !net.present -> FoxDnsPlan(DOH_DUAL, false, REASON_NO_NETWORK)
                noClat -> FoxDnsPlan(DOH_DUAL, true, REASON_V6_NO_CLAT)
                net.privateDnsActive -> FoxDnsPlan(DOH_DUAL, true, REASON_PRIVATE_DNS)
                dohFailedHere -> FoxDnsPlan(DOH_DUAL, true, REASON_DOH_FAILED)
                else -> FoxDnsPlan(DOH_DUAL, false, REASON_ENCRYPTED)
            }
        }
    }
}

/// Remembers, per underlying network, that DoH failed there (a Start or
/// Refresh whose last_error.detail was "no_network" while the network was
/// present and validated — the core files a DoH-only resolution failure
/// under that code, proxy.FailureCode: *net.DNSError → no_network). Keyed by
/// the opaque network identity; in memory only; bounded.
class FoxDnsMemory(private val max: Int = 8) {
    private val failed = LinkedHashMap<String, Boolean>()

    private fun key(net: FoxUnderlay): String? =
        if (!net.present) null else (net.handle?.toString() ?: "") + "|" + net.linkKey

    @Synchronized fun dohFailed(net: FoxUnderlay?): Boolean = net?.let { key(it) }?.let { failed.containsKey(it) } ?: false

    /// Record the outcome of a start/refresh made with [plan] on [net].
    /// Only a failure of an encrypted-only plan on a present, validated
    /// network counts: with the fallback already on, a no_network is not
    /// DoH's fault, and an unvalidated network has no internet to judge.
    @Synchronized fun record(net: FoxUnderlay?, plan: FoxDnsPlan, failureDetail: String?) {
        val k = net?.let { key(it) } ?: return
        if (failureDetail == null) {
            if (!plan.systemFallback) failed.remove(k)
            return
        }
        if (failureDetail != "no_network" || plan.systemFallback || !net.validated) return
        failed.remove(k)
        failed[k] = true
        while (failed.size > max) failed.remove(failed.keys.first())
    }
}

/// The Fox start-config builder: the guardian object of a START, with the
/// network-dependent fields decided here. Every Fox guardian start must be
/// built through this, so `dns` / `dns_system_fallback` are never left to a
/// caller's memory (docs M4-ENGINE-INTEGRATION G-3).
object FoxStartConfigBuilder {
    fun guardian(
        credential: FoxCredential,
        net: FoxUnderlay?,
        dnsPreference: FoxDnsPreference = FoxDnsPreference.AUTO,
        dnsMemory: FoxDnsMemory? = null,
        endpoint: String? = null,
        server: String? = null,
        country: String? = null,
        transports: List<String>? = null,
        startTimeoutMs: Int? = null,
        connectTimeoutMs: Int? = null,
        credentialAck: Boolean = false,
    ): Pair<FoxGuardianConfig, FoxDnsPlan> {
        val plan = FoxNetPlanner.dns(net, dnsPreference, dnsMemory?.dohFailed(net) ?: false)
        val cfg = FoxGuardianConfig(
            credential = credential,
            endpoint = endpoint,
            server = server,
            country = country,
            transports = transports,
            dns = plan.dns,
            dnsSystemFallback = plan.systemFallback,
            startTimeoutMs = startTimeoutMs,
            connectTimeoutMs = connectTimeoutMs,
            credentialAck = credentialAck,
        )
        return cfg to plan
    }
}
