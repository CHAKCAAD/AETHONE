package com.chakcaad.aethone.net

/**
 * Security Phase 1 (A) — the TUN interface plan, decided as pure data and
 * applied to a [TunSink] (the real [android.net.VpnService.Builder] in the
 * service, a recording fake in the JVM tests).
 *
 * The IPv6 rule, from the official `VpnService.Builder.allowFamily`
 * contract: if NO address, route or DNS server of a family is added, every
 * outgoing packet of that family from an app inside the VPN is BLOCKED; as
 * soon as ONE of them is added, the family is allowed — and anything not
 * routed into the TUN then falls through to the underlying network. So a
 * family is either fully captured (address + default route + DNS) or not
 * touched at all; a half-applied IPv6 family is a leak. [apply] enforces
 * that atomically: any failure while adding IPv6 discards the whole
 * builder and rebuilds it IPv4-only, which leaves IPv6 BLOCKED.
 *
 * Never used here (and asserted by the tests): `allowBypass()` and
 * `allowFamily()` — both would open a path around the tunnel.
 */
enum class Ipv6Policy {
    /** IPv6 rides the TUN (zeptun carries it: fdfe:dcba:9876::1/126). */
    CAPTURE,

    /** No IPv6 parameter at all: Android blocks IPv6 for tunneled apps. */
    BLOCK,
}

/** What the plan really ended up as (reported to Dart / Family Shield). */
enum class Ipv6Outcome { CAPTURED, BLOCKED }

/** The calls the plan makes; the production sink wraps a Builder. */
interface TunSink {
    fun setSession(name: String)
    fun setMtu(mtu: Int)
    fun addAddress(address: String, prefix: Int)
    fun addRoute(address: String, prefix: Int)
    fun addDnsServer(address: String)

    /** @throws Exception when the package is not installed / visible. */
    fun addAllowedApplication(pkg: String)

    /** @throws Exception when the package is not installed / visible. */
    fun addDisallowedApplication(pkg: String)
}

data class TunPlan(
    val ipv6: Ipv6Policy,
    val scope: AppScopePlan,
    val mtu: Int = MTU,
    val session: String = SESSION,
) {
    data class Applied(
        val ipv6: Ipv6Outcome,
        /** Packages the Builder really accepted (allow or disallow list). */
        val acceptedPackages: List<String>,
        /** Packages the Builder refused (uninstalled meanwhile, invisible). */
        val refusedPackages: List<String>,
        /** True when the allow-list ended up empty and the plan fell back
         *  to the whole-device rule (only this app excluded). */
        val allowListFellBack: Boolean,
        val ipv6Error: String? = null,
    )

    /**
     * Applies the plan. [newSink] must return a FRESH builder each call: the
     * IPv6 fallback discards the first one (a Builder cannot un-add).
     */
    fun apply(newSink: () -> TunSink): Pair<TunSink, Applied> {
        if (ipv6 == Ipv6Policy.CAPTURE) {
            val sink = newSink()
            base(sink)
            val v6Error = try {
                sink.addAddress(V6_ADDRESS, V6_PREFIX)
                sink.addRoute("::", 0)
                sink.addDnsServer(V6_DNS)
                null
            } catch (e: Exception) {
                e.javaClass.simpleName + (e.message?.let { ": $it" } ?: "")
            }
            if (v6Error == null) {
                return sink to applyScope(sink, Ipv6Outcome.CAPTURED, null)
            }
            // Fail closed: the half-configured builder is dropped; the fresh
            // one never sees an IPv6 parameter, so IPv6 stays blocked.
            val clean = newSink()
            base(clean)
            return clean to applyScope(clean, Ipv6Outcome.BLOCKED, v6Error)
        }
        val sink = newSink()
        base(sink)
        return sink to applyScope(sink, Ipv6Outcome.BLOCKED, null)
    }

    private fun base(sink: TunSink) {
        sink.setSession(session)
        sink.setMtu(mtu)
        sink.addAddress(V4_ADDRESS, V4_PREFIX)
        sink.addRoute("0.0.0.0", 0)
        sink.addDnsServer(V4_DNS)
    }

    private fun applyScope(sink: TunSink, v6: Ipv6Outcome, v6Error: String?): Applied {
        val accepted = ArrayList<String>()
        val refused = ArrayList<String>()
        var fellBack = false
        when (scope.builderMode) {
            AppScopePlan.BuilderMode.ALLOW -> {
                for (pkg in scope.builderPackages) {
                    try {
                        sink.addAllowedApplication(pkg)
                        accepted += pkg
                    } catch (_: Exception) {
                        refused += pkg
                    }
                }
                if (accepted.isEmpty()) {
                    // An allow-list nobody joined would be "everything"
                    // anyway, but mixing lists throws — so the documented
                    // whole-device rule: only this app is outside.
                    fellBack = true
                    runCatching { sink.addDisallowedApplication(scope.selfPackage) }
                }
            }
            AppScopePlan.BuilderMode.DISALLOW -> {
                for (pkg in scope.builderPackages) {
                    try {
                        sink.addDisallowedApplication(pkg)
                        accepted += pkg
                    } catch (_: Exception) {
                        refused += pkg
                    }
                }
            }
        }
        return Applied(v6, accepted, refused, fellBack, v6Error)
    }

    companion object {
        const val SESSION = "AETHONE"
        const val MTU = 1500
        // zeptun's mobile preset (frozen pin): /30 device address, DNS =
        // host(2) answered by the fake-IP DNS; the IPv6 twin on /126.
        const val V4_ADDRESS = "172.19.0.1"
        const val V4_PREFIX = 30
        const val V4_DNS = "172.19.0.2"
        const val V6_ADDRESS = "fdfe:dcba:9876::1"
        const val V6_PREFIX = 126
        const val V6_DNS = "fdfe:dcba:9876::2"
    }
}
