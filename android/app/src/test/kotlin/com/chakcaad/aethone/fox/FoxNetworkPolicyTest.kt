package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.InetAddress

/// M4.3 audit G-4 — what a running guardian session does when the
/// underlying network changes (docs/FOX-NETWORK.md test matrix N1..N12).
/// Pure JVM; the ConnectivityManager glue (FoxNetworkFollower) and a real
/// Wi-Fi ↔ mobile handover are device evidence (NOT TESTED here).
class FoxNetworkPolicyTest {
    private val wifiV4 = FoxUnderlay(true, "wifi", nativeV4 = true, validated = true, handle = 1, linkKey = "w4")
    private val wifiDual = FoxUnderlay(true, "wifi", nativeV4 = true, globalV6 = true, validated = true, handle = 2, linkKey = "wd")
    private val mobileClat = FoxUnderlay(true, "cellular", globalV6 = true, clat = true, validated = true, handle = 3, linkKey = "mc")
    private val mobileNoClat = FoxUnderlay(true, "cellular", globalV6 = true, validated = true, handle = 4, linkKey = "mn")

    private val encrypted = FoxNetPlanner.dns(wifiV4)
    private val withFallback = FoxNetPlanner.dns(mobileNoClat)

    private fun d(p: FoxNetworkPolicy, prev: FoxUnderlay?, next: FoxUnderlay, plan: FoxDnsPlan?, t: Long = 100_000) =
        p.onChange(prev, next, plan, t)

    @Test fun n1_noSession_nothing() {
        assertEquals(FoxNetAction.NONE, d(FoxNetworkPolicy(), wifiV4, mobileClat, null).action)
    }

    @Test fun n2_wifiToMobileWithClat_refresh() {
        val r = d(FoxNetworkPolicy(), wifiDual, mobileClat, encrypted)
        assertEquals(FoxNetAction.REFRESH, r.action)
        assertEquals("switched", r.reason)
    }

    @Test fun n3_wifiV4ToMobileV6OnlyWithoutClat_restart_becauseTheFallbackIsStartOnly() {
        val r = d(FoxNetworkPolicy(), wifiV4, mobileNoClat, encrypted)
        assertEquals(FoxNetAction.RESTART, r.action)
        assertTrue(r.reason, r.reason.startsWith("dns-fallback-needed:"))
    }

    @Test fun n4_mobileV6OnlyToWifi_refresh_aRunningFallbackIsHarmless() {
        assertEquals(FoxNetAction.REFRESH, d(FoxNetworkPolicy(), mobileNoClat, wifiDual, withFallback).action)
    }

    @Test fun n5_lost_waits_thenAvailable_refreshes() {
        val p = FoxNetworkPolicy()
        assertEquals(FoxNetAction.WAIT, d(p, wifiV4, FoxUnderlay.NONE, encrypted).action)
        val r = d(p, FoxUnderlay.NONE, wifiV4, encrypted, 101_000)
        assertEquals(FoxNetAction.REFRESH, r.action)
        assertEquals("available", r.reason)
    }

    @Test fun n6_switchOntoUnvalidated_waits_thenValidated_refreshes() {
        val p = FoxNetworkPolicy()
        val captive = wifiDual.copy(validated = false)
        assertEquals(FoxNetAction.WAIT, d(p, mobileClat, captive, encrypted).action)
        val r = d(p, captive, wifiDual, encrypted, 130_000)
        assertEquals(FoxNetAction.REFRESH, r.action)
        assertEquals("validated", r.reason)
    }

    @Test fun n7_linkChangeBurst_isCoalesced_aSwitchNeverIs() {
        val p = FoxNetworkPolicy(minRefreshIntervalMs = 5_000)
        val a = wifiDual.copy(linkKey = "k1")
        val b = wifiDual.copy(linkKey = "k2")
        val c = wifiDual.copy(linkKey = "k3")
        assertEquals(FoxNetAction.REFRESH, d(p, wifiDual, a, encrypted, 10_000).action)
        assertEquals(FoxNetAction.NONE, d(p, a, b, encrypted, 12_000).action)
        assertEquals(FoxNetAction.REFRESH, d(p, b, c, encrypted, 16_000).action)
        // a real switch right after a refresh still acts
        assertEquals(FoxNetAction.REFRESH, d(p, c, mobileClat, encrypted, 16_500).action)
    }

    @Test fun n8_unchanged_nothing() {
        assertEquals(FoxNetAction.NONE, d(FoxNetworkPolicy(), wifiV4, wifiV4, encrypted).action)
    }

    @Test fun n9_dohKnownBlockedOnTheNewNetwork_restartWithFallback() {
        val mem = FoxDnsMemory()
        mem.record(mobileClat, FoxNetPlanner.dns(mobileClat), "no_network")
        val r = d(FoxNetworkPolicy(memory = mem), wifiV4, mobileClat, encrypted)
        assertEquals(FoxNetAction.RESTART, r.action)
        assertTrue(r.reason.endsWith(FoxNetPlanner.REASON_DOH_FAILED))
    }

    @Test fun n10_clatAppearsOnTheSameNetwork_refresh() {
        val p = FoxNetworkPolicy()
        val r = d(p, mobileNoClat, mobileNoClat.copy(clat = true, linkKey = "mn2"), withFallback)
        assertEquals(FoxNetAction.REFRESH, r.action)
        assertEquals("link-changed", r.reason)
    }

    @Test fun n11_encryptedOnlyPreference_neverRestartsForTheFallback() {
        val p = FoxNetworkPolicy(pref = FoxDnsPreference.ENCRYPTED_ONLY)
        val plan = FoxNetPlanner.dns(wifiV4, FoxDnsPreference.ENCRYPTED_ONLY)
        assertEquals(FoxNetAction.REFRESH, d(p, wifiV4, mobileNoClat, plan).action)
    }

    @Test fun n12_refreshRequest_isTheCoreApiShape() {
        val req = FoxRefreshRequest(networkChanged = true)
        assertEquals("{\"network_changed\":true}", req.toJson())
        @Suppress("UNCHECKED_CAST")
        val m = com.chakcaad.aethone.shield.MiniJson.parse(req.toJson()) as Map<String, Any?>
        assertEquals(null, FoxConfigRules.refreshProblem(m))
    }

    @Test fun globalV6_excludesLinkLocalUlaLoopback() {
        assertTrue(FoxUnderlayProbe.isGlobalV6(InetAddress.getByName("2001:db8::1")))
        assertTrue(FoxUnderlayProbe.isGlobalV6(InetAddress.getByName("2a01:5ec0::1")))
        assertFalse(FoxUnderlayProbe.isGlobalV6(InetAddress.getByName("fe80::1")))
        assertFalse(FoxUnderlayProbe.isGlobalV6(InetAddress.getByName("fd00::1")))
        assertFalse(FoxUnderlayProbe.isGlobalV6(InetAddress.getByName("fc00::1")))
        assertFalse(FoxUnderlayProbe.isGlobalV6(InetAddress.getByName("::1")))
        assertFalse(FoxUnderlayProbe.isGlobalV6(InetAddress.getByName("192.0.2.1")))
    }
}
