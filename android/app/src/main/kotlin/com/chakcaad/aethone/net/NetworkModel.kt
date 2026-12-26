package com.chakcaad.aethone.net

/**
 * Security Phase 1 (C + E) — the pure network model: a settled snapshot of
 * the underlying network and the classification of a change between two
 * of them (JVM-tested; [NetworkWatch] feeds it from ConnectivityManager).
 */
data class NetworkSnapshot(
    /** Network.getNetworkHandle(); null = no default network. */
    val handle: Long?,
    val transport: String,
    val validated: Boolean,
    val captive: Boolean,
    val hasV4: Boolean,
    val hasV6: Boolean,
    /** Opaque fingerprint of addresses + default gateways + DNS. */
    val linkKey: String,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "present" to (handle != null),
        "transport" to transport,
        "validated" to validated,
        "captive" to captive,
        "v4" to hasV4,
        "v6" to hasV6,
    )

    companion object {
        val NONE = NetworkSnapshot(null, "none", false, false, false, false, "")
    }
}

enum class NetworkChange(val wire: String) {
    NONE("none"),
    AVAILABLE("available"),
    LOST("lost"),
    SWITCHED("switched"),
    CAPTIVE("captive"),
    VALIDATED("validated"),
    LINK_CHANGED("link-changed"),
}

object NetworkChangeClassifier {
    /** The single most significant change between two settled snapshots. */
    fun classify(prev: NetworkSnapshot?, next: NetworkSnapshot): NetworkChange {
        if (next.handle == null) {
            return if (prev?.handle == null) NetworkChange.NONE else NetworkChange.LOST
        }
        if (prev == null || prev.handle == null) {
            return if (next.captive) NetworkChange.CAPTIVE else NetworkChange.AVAILABLE
        }
        if (prev.handle != next.handle) {
            return if (next.captive) NetworkChange.CAPTIVE else NetworkChange.SWITCHED
        }
        if (next.captive && !prev.captive) return NetworkChange.CAPTIVE
        if (next.validated && (!prev.validated || prev.captive)) return NetworkChange.VALIDATED
        if (prev.linkKey != next.linkKey || prev.hasV4 != next.hasV4 || prev.hasV6 != next.hasV6) {
            return NetworkChange.LINK_CHANGED
        }
        return NetworkChange.NONE
    }
}
