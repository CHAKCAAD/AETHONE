package com.chakcaad.aethone.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TunPlanTest {
    private val self = "com.chakcaad.aethone"
    private fun wholeDevice() = AppScopePlanner.plan("all", emptyList(), emptyList(), self, FakeFacts(mapOf(self to 10100)))

    private fun applyWith(plan: TunPlan, failOn: (String) -> Boolean = { false }, installed: (String) -> Boolean = { true }):
        Triple<RecordingSink, TunPlan.Applied, List<RecordingSink>> {
        val made = ArrayList<RecordingSink>()
        val (sink, applied) = plan.apply { RecordingSink(failOn, installed).also { made += it } }
        return Triple(sink as RecordingSink, applied, made)
    }

    @Test fun blockPolicy_configuresNoIpv6AtAll_soAndroidBlocksIt() {
        val (sink, applied, made) = applyWith(TunPlan(Ipv6Policy.BLOCK, wholeDevice()))
        assertEquals(1, made.size)
        assertEquals(Ipv6Outcome.BLOCKED, applied.ipv6)
        assertTrue("no IPv6 parameter may reach the Builder: ${sink.v6Calls}", sink.v6Calls.isEmpty())
        assertTrue(sink.calls.containsAll(listOf("addr:172.19.0.1/30", "route:0.0.0.0/0", "dns:172.19.0.2", "mtu:1500", "session:AETHONE")))
        assertTrue("loop prevention: the app itself is outside", "disallow:$self" in sink.calls)
    }

    @Test fun capturePolicy_addsAddressRouteAndDnsTogether() {
        val (sink, applied, _) = applyWith(TunPlan(Ipv6Policy.CAPTURE, wholeDevice()))
        assertEquals(Ipv6Outcome.CAPTURED, applied.ipv6)
        assertNull(applied.ipv6Error)
        assertTrue(sink.calls.containsAll(listOf("addr:fdfe:dcba:9876::1/126", "route:::/0", "dns:fdfe:dcba:9876::2")))
    }

    @Test fun captureFailingAtRoute_rebuildsIpv4Only_neverHalfAppliedIpv6() {
        // The old leak: address added (family ALLOWED), ::/0 refused ->
        // IPv6 falls through to the physical network.
        val (sink, applied, made) = applyWith(TunPlan(Ipv6Policy.CAPTURE, wholeDevice()), failOn = { it == "route:::/0" })
        assertEquals("the poisoned builder is discarded", 2, made.size)
        assertTrue(made[0].calls.contains("addr:fdfe:dcba:9876::1/126"))
        assertEquals(Ipv6Outcome.BLOCKED, applied.ipv6)
        assertNotNull(applied.ipv6Error)
        assertTrue("the established builder has no IPv6 at all: ${sink.v6Calls}", sink.v6Calls.isEmpty())
        assertTrue("route:0.0.0.0/0" in sink.calls)
    }

    @Test fun captureFailingAtAddressOrDns_alsoFailsClosed() {
        for (bad in listOf("addr:fdfe:dcba:9876::1/126", "dns:fdfe:dcba:9876::2")) {
            val (sink, applied, _) = applyWith(TunPlan(Ipv6Policy.CAPTURE, wholeDevice()), failOn = { it == bad })
            assertEquals(bad, Ipv6Outcome.BLOCKED, applied.ipv6)
            assertTrue(bad, sink.v6Calls.isEmpty())
        }
    }

    @Test fun sinkContractHasNoBypassPrimitives() {
        val names = TunSink::class.java.methods.map { it.name }.toSet()
        assertFalse("allowBypass would let apps side-step the tunnel", "allowBypass" in names)
        assertFalse("allowFamily would let a family fall through", "allowFamily" in names)
    }

    @Test fun allowMode_recordsRefusedPackages_andFallsBackWhenNoneAccepted() {
        val facts = FakeFacts(mapOf(self to 1, "a.app" to 10200, "b.app" to 10201))
        val scope = AppScopePlanner.plan("allow", listOf("a.app", "b.app"), emptyList(), self, facts)
        val (sink, applied, _) = applyWith(TunPlan(Ipv6Policy.BLOCK, scope), installed = { it != "b.app" })
        assertEquals(listOf("a.app"), applied.acceptedPackages)
        assertEquals(listOf("b.app"), applied.refusedPackages)
        assertFalse(applied.allowListFellBack)
        assertFalse("allow mode never mixes in a disallow list", sink.calls.any { it.startsWith("disallow:") })

        val (sink2, applied2, _) = applyWith(TunPlan(Ipv6Policy.BLOCK, scope), installed = { it == self })
        assertTrue(applied2.allowListFellBack)
        assertTrue("disallow:$self" in sink2.calls)
        assertFalse(sink2.calls.any { it.startsWith("allow:") })
    }

    @Test fun disallowMode_appliesPlannerOutput() {
        val facts = FakeFacts(mapOf(self to 10100, "x.app" to 10300))
        val scope = AppScopePlanner.plan("disallow", listOf("x.app"), emptyList(), self, facts)
        val (sink, applied, _) = applyWith(TunPlan(Ipv6Policy.BLOCK, scope))
        assertEquals(listOf("disallow:$self", "disallow:x.app"), sink.calls.filter { it.startsWith("disallow:") })
        assertTrue(applied.refusedPackages.isEmpty())
    }

    @Test fun sharedUidPick_neverReachesTheBuilder() {
        // x.app shares its UID with y.app (not excluded): excluding x would
        // silently exclude y too -> not applied, reported.
        val facts = FakeFacts(mapOf(self to 10100, "x.app" to 10400, "y.app" to 10400))
        val scope = AppScopePlanner.plan("disallow", listOf("x.app"), emptyList(), self, facts)
        val (sink, _, _) = applyWith(TunPlan(Ipv6Policy.BLOCK, scope))
        assertFalse(sink.calls.any { it == "disallow:x.app" })
        assertEquals(listOf("y.app"), scope.report.skippedSharedUid["x.app"])
    }
}
