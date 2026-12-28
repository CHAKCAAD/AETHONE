package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.InetAddress

/// M4.3 Workstream B1 — the control-plane DNS decision and the Fox start-
/// config builder, per underlying network (docs/FOX-NETWORK.md test matrix
/// rows D1..D12). Pure JVM: these pin the CONFIG the app sends; what the
/// core and a real carrier then do is device evidence (NOT TESTED here).
class FoxNetPlanTest {
    private val cred = FoxCredential.Refresh("r".repeat(40))

    private val v4Only = FoxUnderlay(true, "wifi", nativeV4 = true, validated = true, handle = 100, linkKey = "a")
    private val dual = FoxUnderlay(true, "wifi", nativeV4 = true, globalV6 = true, validated = true, handle = 101, linkKey = "b")
    private val v6Clat = FoxUnderlay(true, "cellular", globalV6 = true, clat = true, validated = true, handle = 102, linkKey = "c")
    private val v6NoClat = FoxUnderlay(true, "cellular", globalV6 = true, validated = true, handle = 103, linkKey = "d")
    private val privDns = dual.copy(privateDnsActive = true, handle = 104)

    @Test fun families_classification() {
        assertEquals(FoxFamilies.V4_ONLY, v4Only.families)
        assertEquals(FoxFamilies.DUAL, dual.families)
        assertEquals(FoxFamilies.V6_ONLY_CLAT, v6Clat.families)
        assertEquals(FoxFamilies.V6_ONLY_NO_CLAT, v6NoClat.families)
        assertEquals(FoxFamilies.NONE, FoxUnderlay.NONE.families)
        assertEquals(FoxFamilies.UNKNOWN, FoxUnderlay(true).families)
        assertTrue(v6Clat.v4Reachable)
        assertFalse(v6NoClat.v4Reachable)
    }

    @Test fun d1_ipv4Only_encryptedOnly() {
        val p = FoxNetPlanner.dns(v4Only)
        assertFalse(p.systemFallback)
        assertEquals(FoxNetPlanner.REASON_ENCRYPTED, p.reason)
        assertTrue(p.dns.containsAll(FoxNetPlanner.DOH_V4))
    }

    @Test fun d2_dualStack_encryptedOnly() {
        val p = FoxNetPlanner.dns(dual)
        assertFalse(p.systemFallback)
        assertEquals(FoxNetPlanner.DOH_DUAL, p.dns)
    }

    @Test fun d3_ipv6OnlyWithClat_encryptedOnly_v4LiteralsReachableThroughClat() {
        val p = FoxNetPlanner.dns(v6Clat)
        assertFalse(p.systemFallback)
        assertTrue(p.dns.containsAll(FoxNetPlanner.DOH_V4))
        assertTrue(p.dns.containsAll(FoxNetPlanner.DOH_V6))
    }

    @Test fun d4_ipv6OnlyWithoutClat_v6DohPlusSystemFallback() {
        val p = FoxNetPlanner.dns(v6NoClat)
        assertTrue("the only network where IPv4 DoH cannot work gets the fallback", p.systemFallback)
        assertEquals(FoxNetPlanner.REASON_V6_NO_CLAT, p.reason)
        assertTrue("IPv6 DoH literals are offered first", p.dns.containsAll(FoxNetPlanner.DOH_V6))
        assertNull(p.warning)
    }

    @Test fun d5_dohUnreachableHere_enablesFallback_onlyOnThatNetwork() {
        val mem = FoxDnsMemory()
        val plan = FoxNetPlanner.dns(v4Only)
        mem.record(v4Only, plan, "no_network")
        assertTrue(mem.dohFailed(v4Only))
        assertTrue(FoxNetPlanner.dns(v4Only, dohFailedHere = mem.dohFailed(v4Only)).systemFallback)
        assertEquals(FoxNetPlanner.REASON_DOH_FAILED, FoxNetPlanner.dns(v4Only, dohFailedHere = true).reason)
        // another network (Wi-Fi -> mobile) starts encrypted again
        assertFalse(mem.dohFailed(dual))
        assertFalse(FoxNetPlanner.dns(dual, dohFailedHere = mem.dohFailed(dual)).systemFallback)
    }

    @Test fun d6_dohReachable_success_clearsTheMark() {
        val mem = FoxDnsMemory()
        val plan = FoxNetPlanner.dns(v4Only)
        mem.record(v4Only, plan, "no_network")
        mem.record(v4Only, plan, null)
        assertFalse(mem.dohFailed(v4Only))
    }

    @Test fun d7_failuresThatAreNotDoh_doNotFlipTheNetwork() {
        val mem = FoxDnsMemory()
        val plan = FoxNetPlanner.dns(v4Only)
        for (detail in listOf("unreachable", "refused", "sign_in", "quota", "region", "server", "other")) {
            mem.record(v4Only, plan, detail)
        }
        assertFalse(mem.dohFailed(v4Only))
        // a no_network on an UNVALIDATED network says nothing about DoH
        val unvalidated = v4Only.copy(validated = false)
        mem.record(unvalidated, plan, "no_network")
        assertFalse(mem.dohFailed(unvalidated))
        // a no_network while the fallback was already on is not DoH's fault
        mem.record(v6NoClat, FoxNetPlanner.dns(v6NoClat), "no_network")
        assertFalse(mem.dohFailed(v6NoClat))
    }

    @Test fun dnsMemory_isBounded() {
        val mem = FoxDnsMemory(max = 3)
        val plan = FoxNetPlanner.dns(v4Only)
        val nets = (1..5).map { v4Only.copy(handle = it.toLong()) }
        nets.forEach { mem.record(it, plan, "no_network") }
        assertFalse(mem.dohFailed(nets[0]))
        assertFalse(mem.dohFailed(nets[1]))
        assertTrue(mem.dohFailed(nets[4]))
    }

    @Test fun d8_privateDnsActive_allowsFallback_systemPathIsEncrypted() {
        val p = FoxNetPlanner.dns(privDns)
        assertTrue(p.systemFallback)
        assertEquals(FoxNetPlanner.REASON_PRIVATE_DNS, p.reason)
    }

    @Test fun d9_noOrUnknownNetwork_encryptedOnly() {
        assertFalse(FoxNetPlanner.dns(null).systemFallback)
        assertFalse(FoxNetPlanner.dns(FoxUnderlay.NONE).systemFallback)
        assertFalse(FoxNetPlanner.dns(FoxUnderlay(true)).systemFallback)
    }

    @Test fun d10_preferences_override() {
        for (n in listOf(v4Only, dual, v6Clat, v6NoClat, privDns)) {
            assertTrue(FoxNetPlanner.dns(n, FoxDnsPreference.ALLOW_SYSTEM).systemFallback)
            assertFalse(FoxNetPlanner.dns(n, FoxDnsPreference.ENCRYPTED_ONLY, dohFailedHere = true).systemFallback)
        }
        assertEquals(FoxNetPlanner.WARN_V6_NO_FALLBACK, FoxNetPlanner.dns(v6NoClat, FoxDnsPreference.ENCRYPTED_ONLY).warning)
        assertNull(FoxNetPlanner.dns(dual, FoxDnsPreference.ENCRYPTED_ONLY).warning)
    }

    @Test fun d11_dohList_isTheSameOnEveryNetwork_soANetworkChangeNeverNeedsANewList() {
        val lists = listOf(v4Only, dual, v6Clat, v6NoClat, privDns, FoxUnderlay.NONE).map { FoxNetPlanner.dns(it).dns }
        assertTrue(lists.all { it == FoxNetPlanner.DOH_DUAL })
        assertEquals(6, FoxNetPlanner.DOH_DUAL.size)
        // the upstream Automatic list is kept, in its order, first
        assertEquals(FoxNetPlanner.DOH_V4, FoxNetPlanner.DOH_DUAL.take(3))
    }

    @Test fun dohSpecs_areValidCoreSpecs_ipLiteralHosts_https() {
        for (spec in FoxNetPlanner.DOH_DUAL) {
            assertTrue(spec, spec.startsWith("https://"))
            assertTrue(spec, spec.endsWith("/dns-query"))
            val host = spec.removePrefix("https://").substringBefore("/dns-query").removePrefix("[").removeSuffix("]")
            // a literal: no system DNS is needed to reach the DoH server itself
            assertTrue(spec, host.all { it.isDigit() || it in "abcdef.:" })
            InetAddress.getByName(host) // parses as a literal (no lookup for literals)
        }
        assertTrue(FoxNetPlanner.DOH_V6.all { it.startsWith("https://[") })
    }

    @Test fun d12_builder_emitsDnsFields_andPassesTheSharedConfigRules() {
        val cases = mapOf(v4Only to false, dual to false, v6Clat to false, v6NoClat to true, privDns to true)
        for ((net, fallback) in cases) {
            val (cfg, plan) = FoxStartConfigBuilder.guardian(cred, net)
            assertEquals(fallback, plan.systemFallback)
            val m = cfg.toJsonMap()
            assertEquals(FoxNetPlanner.DOH_DUAL, m["dns"])
            assertEquals(if (fallback) true else null, m["dns_system_fallback"])
            assertNull(FoxConfigRules.guardianProblem(m))
            val session = FoxSession.guardian(cfg)
            @Suppress("UNCHECKED_CAST")
            val parsed = MiniJson.parse(session.configJson()) as Map<String, Any?>
            assertNull(FoxConfigRules.startProblem(parsed))
            val g = parsed["guardian"] as Map<*, *>
            assertEquals(FoxNetPlanner.DOH_DUAL, g["dns"])
        }
    }

    @Test fun builder_usesDnsMemory_andKeepsOtherOptions() {
        val mem = FoxDnsMemory()
        mem.record(dual, FoxNetPlanner.dns(dual), "no_network")
        val (cfg, plan) = FoxStartConfigBuilder.guardian(
            cred, dual, dnsMemory = mem, country = "DE", transports = listOf("h2"), credentialAck = true,
        )
        assertTrue(plan.systemFallback)
        val m = cfg.toJsonMap()
        assertEquals("DE", m["country"])
        assertEquals(listOf("h2"), m["transports"])
        assertEquals(true, m["credential_ack"])
        assertEquals(true, m["dns_system_fallback"])
    }

    @Test fun builder_neverLeaksTheCredentialInPlanOrToString() {
        val (cfg, plan) = FoxStartConfigBuilder.guardian(cred, v6NoClat)
        assertFalse(plan.toString().contains("rrrr"))
        assertFalse(cfg.toString().contains("rrrr"))
        assertNotNull(plan.reason)
    }
}
