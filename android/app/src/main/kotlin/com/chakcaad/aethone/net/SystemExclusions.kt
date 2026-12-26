package com.chakcaad.aethone.net

/**
 * Security Phase 1 (C + D, GitHub issue #16 items 1-2) — the curated system
 * connectivity exclusions.
 *
 * Deliberately tiny: ONLY the captive-portal sign-in app (AOSP and the
 * Google mainline build). It is the one system component a user must
 * reach on a hotel / airport Wi-Fi BEFORE any tunnel can work, and its only
 * job is loading the network's own login page. Network validation itself
 * (the NetworkStack's probes) already binds its sockets to the physical
 * network and is not routed through a VPN, so it needs no exclusion; the
 * network stack is therefore NOT in this list (excluding it would add a
 * bypass path without a demonstrated need).
 *
 * The packages have no launcher activity, so Android 11+ package visibility
 * hides them unless named: the manifest declares exactly these two in
 * `<queries><package/>` — no QUERY_ALL_PACKAGES.
 *
 * Off by default. "public_wifi" applies them only in the whole-device and
 * disallow modes (outside an allow-list they are already direct).
 */
object SystemExclusions {
    const val PROFILE_OFF = "off"
    const val PROFILE_PUBLIC_WIFI = "public_wifi"

    val CAPTIVE_PORTAL_LOGIN: List<String> = listOf(
        "com.android.captiveportallogin",
        "com.google.android.captiveportallogin",
    )

    fun normalize(profile: String?): String =
        if (profile == PROFILE_PUBLIC_WIFI) PROFILE_PUBLIC_WIFI else PROFILE_OFF

    fun packagesFor(profile: String?): List<String> = when (normalize(profile)) {
        PROFILE_PUBLIC_WIFI -> CAPTIVE_PORTAL_LOGIN
        else -> emptyList()
    }
}
