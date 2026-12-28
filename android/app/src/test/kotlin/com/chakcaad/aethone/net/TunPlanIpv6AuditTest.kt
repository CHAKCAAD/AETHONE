package com.chakcaad.aethone.net

import com.chakcaad.aethone.routing.HybridPolicy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.net.InetAddress

/**
 * Workstream G (IPv6 / TUN routing audit, docs/IPV6-ROUTING-AUDIT.md) —
 * pins the TunPlan behaviours the audit relies on that [TunPlanTest] does
 * not already assert. Pure JVM: the sink is the recording fake, so these
 * pin the PLAN, not what Android's Builder / netd do with it (device
 * behaviour is NOT TESTED here).
 */
class TunPlanIpv6AuditTest {
    private val self = "com.chakcaad.aethone"

    private fun scope(mode: String, picks: List<String> = emptyList(), facts: Map<String, Int> = emptyMap()): AppScopePlan =
        AppScopePlanner.plan(mode, picks, emptyList(), self, FakeFacts(mapOf(self to 10100) + facts))

    private fun run(
        plan: TunPlan,
        failOn: (String) -> Boolean = { false },
        installed: (String) -> Boolean = { true },
    ): Triple<RecordingSink, TunPlan.Applied, List<RecordingSink>> {
        val made = ArrayList<RecordingSink>()
        val (sink, applied) = plan.apply { RecordingSink(failOn, installed).also { made += it } }
        return Triple(sink as RecordingSink, applied, made)
    }

    private val v6Trio = listOf("addr:fdfe:dcba:9876::1/126", "route:::/0", "dns:fdfe:dcba:9876::2")
    private val v4Trio = listOf("addr:172.19.0.1/30", "route:0.0.0.0/0", "dns:172.19.0.2")

    private fun scopes(): Map<String, AppScopePlan> = mapOf(
        "all" to scope("all"),
        "allow" to scope("allow", listOf("a.app"), mapOf("a.app" to 10200)),
        "disallow" to scope("disallow", listOf("x.app"), mapOf("x.app" to 10300)),
    )

    // --- IPv4 is ALWAYS fully captured -------------------------------------

    @Test fun ipv4_isFullyCaptured_exactlyOnce_forEveryPolicyAndScope() {
        for (policy in Ipv6Policy.values()) for ((name, sc) in scopes()) {
            val (sink, _, _) = run(TunPlan(policy, sc))
            for (c in v4Trio) {
                assertEquals("$policy/$name: $c exactly once", 1, sink.calls.count { it == c })
            }
            assertEquals("$policy/$name: one session", 1, sink.calls.count { it.startsWith("session:") })
            assertEquals("$policy/$name: one mtu", 1, sink.calls.count { it.startsWith("mtu:") })
        }
    }

    @Test fun ipv4_isConfiguredBeforeAnyIpv6Parameter() {
        val (sink, _, _) = run(TunPlan(Ipv6Policy.CAPTURE, scope("all")))
        val lastV4 = v4Trio.maxOf { sink.calls.indexOf(it) }
        val firstV6 = v6Trio.minOf { sink.calls.indexOf(it) }
        assertTrue("v4 base precedes v6: ${sink.calls}", lastV4 < firstV6)
    }

    @Test fun ipv4Failure_isNeverSwallowed_noV4lessTunIsReturned() {
        // A refused IPv4 parameter must surface (the caller fails the start);
        // TunPlan must never hand back a builder without the IPv4 default route.
        for (policy in Ipv6Policy.values()) for (bad in v4Trio) {
            try {
                run(TunPlan(policy, scope("all")), failOn = { it == bad })
                fail("$policy: $bad refused but apply() returned a sink")
            } catch (_: IllegalArgumentException) {
                // expected: RecordingSink throws IllegalArgumentException
            }
        }
    }

    // --- IPv6: all-or-nothing, outcome matches the established builder -----

    @Test fun block_neverTouchesIpv6_inAnyScopeMode_includingAllowFallback() {
        val all = scopes() + ("allowFallback" to scope("allow", listOf("gone.app"), mapOf("gone.app" to 10500)))
        for ((name, sc) in all) {
            val (sink, applied, made) = run(TunPlan(Ipv6Policy.BLOCK, sc), installed = { it != "gone.app" })
            assertEquals(name, 1, made.size)
            assertEquals(name, Ipv6Outcome.BLOCKED, applied.ipv6)
            assertTrue("$name: ${sink.v6Calls}", sink.v6Calls.isEmpty())
            assertFalse("$name: no route other than the v4 default", sink.calls.any { it.startsWith("route:") && it != "route:0.0.0.0/0" })
        }
    }

    @Test fun capture_success_addsExactlyTheTrio_andNoOtherIpv6Route() {
        for ((name, sc) in scopes()) {
            val (sink, applied, made) = run(TunPlan(Ipv6Policy.CAPTURE, sc))
            assertEquals(name, 1, made.size)
            assertEquals(name, Ipv6Outcome.CAPTURED, applied.ipv6)
            assertNull(name, applied.ipv6Error)
            assertEquals(name, v6Trio.toSet(), sink.v6Calls.toSet())
            for (c in v6Trio) assertEquals("$name $c once", 1, sink.calls.count { it == c })
            val routes = sink.calls.filter { it.startsWith("route:") }
            assertEquals("$name: only the two default routes", listOf("route:0.0.0.0/0", "route:::/0"), routes)
        }
    }

    @Test fun outcomeMatchesEstablishedBuilder_forEveryInjectedIpv6FailurePoint() {
        // Property over every v6 call: CAPTURED <=> the returned builder has
        // the whole trio; BLOCKED <=> it has none. Never a partial family.
        for ((name, sc) in scopes()) for (bad in v6Trio + listOf("<none>")) {
            val (sink, applied, _) = run(TunPlan(Ipv6Policy.CAPTURE, sc), failOn = { it == bad })
            val v6 = sink.v6Calls.toSet()
            when (applied.ipv6) {
                Ipv6Outcome.CAPTURED -> assertEquals("$name/$bad", v6Trio.toSet(), v6)
                Ipv6Outcome.BLOCKED -> assertTrue("$name/$bad: $v6", v6.isEmpty())
            }
            assertEquals("$name/$bad", bad == "<none>", applied.ipv6 == Ipv6Outcome.CAPTURED)
            assertEquals("$name/$bad: error iff blocked-by-failure", bad != "<none>", applied.ipv6Error != null)
        }
    }

    @Test fun captureFallback_discardedBuilderNeverReceivedTheAppScope() {
        // The poisoned first builder is dropped before applyScope: nothing
        // about the app scope is decided on it (it is never established).
        val sc = scope("disallow", listOf("x.app"), mapOf("x.app" to 10300))
        val (sink, applied, made) = run(TunPlan(Ipv6Policy.CAPTURE, sc), failOn = { it == "route:::/0" })
        assertEquals(2, made.size)
        assertTrue(made[0].calls.none { it.startsWith("allow:") || it.startsWith("disallow:") })
        assertTrue("disallow:$self" in sink.calls && "disallow:x.app" in sink.calls)
        assertEquals(listOf(self, "x.app"), applied.acceptedPackages)
        assertEquals(Ipv6Outcome.BLOCKED, applied.ipv6)
    }

    @Test fun captureWithAllowListFallback_stillCaptures_andExcludesOnlySelf() {
        val sc = scope("allow", listOf("gone.app"), mapOf("gone.app" to 10500))
        val (sink, applied, _) = run(TunPlan(Ipv6Policy.CAPTURE, sc), installed = { it != "gone.app" })
        assertTrue(applied.allowListFellBack)
        assertEquals(Ipv6Outcome.CAPTURED, applied.ipv6)
        assertEquals(listOf("disallow:$self"), sink.calls.filter { it.startsWith("allow:") || it.startsWith("disallow:") })
    }

    @Test fun selfPackage_isOutsideTheTunnel_inEveryMode_soEngineSocketsNeverLoop() {
        // The engines (aether/psiphon/lantern/fox) run in this uid: in
        // allow mode the app is simply not on the list, otherwise it is
        // explicitly disallowed. This is what makes their sockets go out
        // on the underlying network (v4, v6 or CLAT) instead of the TUN.
        for (policy in Ipv6Policy.values()) for ((name, sc) in scopes()) {
            val (sink, _, _) = run(TunPlan(policy, sc))
            assertFalse("$policy/$name", "allow:$self" in sink.calls)
            val allowMode = sink.calls.any { it.startsWith("allow:") }
            assertTrue("$policy/$name", allowMode || "disallow:$self" in sink.calls)
        }
    }

    // --- address-plan invariants the zeptun side depends on ----------------

    private fun bytes(a: String) = InetAddress.getByName(a).address
    private fun inPrefix(a: String, net: String, bits: Int) = HybridPolicy.Cidr(bytes(net), bits).contains(bytes(a))

    @Test fun mtu_isAtLeastTheIpv6Minimum() {
        assertTrue("IPv6 needs MTU >= 1280 (RFC 8200)", TunPlan.MTU >= 1280)
    }

    @Test fun dnsServers_areHost2OfTheirOwnPrefix_matchingZeptunDnsAddressDerivation() {
        // zeptun config.zig dnsAddress4/6: device prefix host(2), only for
        // /30-or-shorter (v4) and /126-or-shorter (v6).
        assertTrue(TunPlan.V4_PREFIX <= 30 && TunPlan.V6_PREFIX <= 126)
        val v4 = bytes(TunPlan.V4_ADDRESS); val d4 = bytes(TunPlan.V4_DNS)
        assertEquals(2, (d4[3].toInt() and 3)); assertTrue(inPrefix(TunPlan.V4_DNS, "172.19.0.0", TunPlan.V4_PREFIX))
        assertEquals(1, (v4[3].toInt() and 3))
        val d6 = bytes(TunPlan.V6_DNS)
        assertEquals(2, (d6[15].toInt() and 3)); assertTrue(inPrefix(TunPlan.V6_DNS, "fdfe:dcba:9876::", TunPlan.V6_PREFIX))
    }

    @Test fun tunAddresses_doNotOverlapZeptunFakeIpRanges() {
        // zeptun DnsConfig defaults: fake_range4 198.18.0.0/15, fake_range6
        // fc00::/18. A TUN address inside a fake range would be answered as
        // a fake mapping.
        for (a in listOf(TunPlan.V4_ADDRESS, TunPlan.V4_DNS)) assertFalse(a, inPrefix(a, "198.18.0.0", 15))
        for (a in listOf(TunPlan.V6_ADDRESS, TunPlan.V6_DNS)) assertFalse(a, inPrefix(a, "fc00::", 18))
    }

    @Test fun hybridCidr_ipv4RuleNeverMatchesIpv6Destinations_includingNat64Synthesized() {
        // Pinned current behaviour (audit finding G-7): a v4 CIDR rule does
        // not match the RFC 6052 NAT64 form (64:ff9b::/96) of the same
        // address. Only relevant for flows that did not use the tunnel DNS
        // (fake-IP flows are matched by name, before CIDR).
        val policy = HybridPolicy.build(
            "p", listOf("default", "alt"),
            listOf(HybridPolicy.Rule("r1", HybridPolicy.Kind.CIDR, "1.2.3.0/24", "alt")),
        )
        assertEquals(HybridPolicy.Decision.Route(1, "r1"), policy.decide(emptyList(), null, bytes("1.2.3.4")))
        assertEquals(HybridPolicy.Decision.Route(0, null), policy.decide(emptyList(), null, bytes("64:ff9b::102:304")))
    }
}
