package com.chakcaad.aethone.routing

import com.chakcaad.aethone.routing.HybridPolicy.Decision
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/// Hybrid routing UX — the JVM half of the selection → engine boundary.
///
/// test/hybrid_routing_ux_test.dart pins, in
/// src/test/resources/hybrid/app_selection_policies.json, the EXACT policy
/// document the Flutter side sends (start extra `hybridRouting` /
/// `hybridRoutingUpdate`) for the UI selection {Telegram, Instagram} on
/// each of the six hybrid protocols, plus the route the UI shows for
/// each app. This test feeds that document through the REAL native path —
/// HybridRouter.parse → HybridPolicy.build → decide — and checks the
/// engine answers what the UI shows: chosen apps on the protocol's second
/// route, every other app on route 0 (the protocol's main route, the
/// unchanged default listener). No engine code is changed by this work.
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class HybridAppSelectionBoundaryTest {
    private fun fixture(): JSONObject {
        val stream = javaClass.classLoader!!.getResourceAsStream("hybrid/app_selection_policies.json")
        assertNotNull("fixture on the test classpath", stream)
        return JSONObject(stream!!.bufferedReader().use { it.readText() })
    }

    @Test fun everyProtocolRoutesWhatTheUiShows() {
        val cases = fixture().getJSONArray("cases")
        assertEquals(6, cases.length()) // v1.2: + the Lantern pair
        val seen = mutableSetOf<String>()
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val profile = c.getString("profile")
            seen += profile
            val cfg = HybridRouter.parse(c.getJSONObject("policy").toString())
            assertNotNull("$profile policy parses", cfg)
            cfg!!
            assertEquals(profile, cfg.profile)
            // exactly the protocol's two real listeners, default first
            assertEquals(2, cfg.endpoints.size)
            val policy = HybridPolicy.build(cfg.profile, cfg.endpoints.keys.toList(), cfg.rules)
            assertTrue("$profile: no rule rejected", policy.rejected.isEmpty())
            val chosen = c.getJSONArray("chosen").let { a -> (0 until a.length()).map { a.getString(it) }.toSet() }
            assertEquals(chosen, policy.appPackages)

            val expect = c.getJSONArray("expect")
            for (j in 0 until expect.length()) {
                val e = expect.getJSONObject(j)
                val owner = e.getString("owner")
                // an app-owned flow, with and without a resolved name / IP:
                // the app choice decides alone (no website / IP rules here)
                for (d in listOf(
                    policy.decide(listOf(owner), null, byteArrayOf(1, 1, 1, 1)),
                    policy.decide(listOf(owner), "example.com", null),
                )) {
                    val route = (d as Decision.Route).tunnel
                    val tunnel = policy.tunnels[route]
                    assertEquals("$profile/$owner tunnel", e.getString("tunnel"), tunnel)
                    assertEquals("$profile/$owner endpoint", e.getString("endpoint"), cfg.endpoints[tunnel])
                    if (owner in chosen) {
                        assertEquals("$profile/$owner takes the second route", 1, route)
                    } else {
                        assertEquals("$profile/$owner stays on the main route (route 0)", 0, route)
                    }
                }
            }
            // a flow nobody owns (unattributed) keeps the main route
            assertEquals(0, (policy.decide(emptyList(), null, byteArrayOf(8, 8, 8, 8)) as Decision.Route).tunnel)
        }
        assertEquals(
            setOf("psiphonChain", "psiphonReverse", "torChain", "torReverse", "lanternChain", "lanternReverse"),
            seen,
        )
    }

    @Test fun noSelectionMeansEveryAppOnTheMainRoute() {
        val cases = fixture().getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val doc = JSONObject(c.getJSONObject("policy").toString())
            doc.put("rules", org.json.JSONArray())
            val cfg = HybridRouter.parse(doc.toString())!!
            val policy = HybridPolicy.build(cfg.profile, cfg.endpoints.keys.toList(), cfg.rules)
            assertEquals(0, policy.activeCount)
            for (pkg in listOf("org.telegram.messenger", "com.whatsapp")) {
                assertEquals(0, (policy.decide(listOf(pkg), null, byteArrayOf(1, 1, 1, 1)) as Decision.Route).tunnel)
            }
        }
    }
}
