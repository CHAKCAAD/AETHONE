package com.chakcaad.aethone.fox

import com.chakcaad.aethone.fox.FoxGuardianEngineTest.FakeCore
import com.chakcaad.aethone.fox.vault.CountingDirSync
import com.chakcaad.aethone.fox.vault.FakeCredentialCipher
import com.chakcaad.aethone.fox.vault.FoxVault
import com.chakcaad.aethone.fox.vault.StoredCredential
import com.chakcaad.aethone.fox.vault.Tokens
import com.chakcaad.aethone.shield.MiniJson
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/// M4.3 sync — the pieces the four workstreams left unwired, now wired
/// through [FoxGuardianEngine] + [FoxGuardianNet]:
///  * START options are built by FoxStartConfigBuilder.guardian on the
///    underlay read at start, with the DoH memory and credential_ack =
///    the loaded core's capability (B ⨯ A);
///  * the DoH memory records START / FoxRefresh outcomes (B);
///  * the network follower starts after a successful START and stops with
///    every end of the session; its REFRESH/RESTART decisions act on the
///    session (B G-4);
///  * the 1824 Shield guard follows the engine lifecycle, including a
///    session the core ended itself (C1).
/// MOCK only: fake core (CORE-API-2 rev 2.1 §9), real FoxVault on a temp dir,
/// fake underlay/follower. No libfoxcore, no Android, no network.
class FoxGuardianEngineNetTest {
    @get:Rule val tmp = TemporaryFolder()

    private val opened = mutableListOf<FoxVault>()
    private val logs = mutableListOf<String>()

    @Before fun resetGuard() = FoxPortGuard.resetForTest()
    @After fun tearDown() {
        opened.forEach { runCatching { it.close() } }
        FoxPortGuard.resetForTest()
    }

    private fun vault(): FoxVault = FoxVault.open(File(tmp.root, "vault"), FakeCredentialCipher(), CountingDirSync()).also {
        opened += it
        it.store(StoredCredential(StoredCredential.Kind.REFRESH, Tokens.refresh(1)))
    }

    /// The production FoxCoreClient arms the guard after a START that passed
    /// the port contract and releases it on STOP / core-ended / death; this
    /// wrapper does exactly those calls around the fake core, so the test
    /// sees the guard the way Family Shield would.
    class GuardedCore(val inner: FakeCore, private val port: Int = FoxPorts.FOX_SOCKS) : FoxEngineCore by inner {
        var startNoNetwork = false
        var refreshFails = false
        var sessionEndedCalls = 0
        val refreshes = mutableListOf<FoxRefreshRequest>()

        override fun start(session: FoxSession): FoxEngineReply {
            if (startNoNetwork) {
                inner.configs += MiniJson.parse(session.configJson()) as Map<*, *>
                inner.lastError = FoxFailurePolicy.E_UPSTREAM to "no_network"
                val j = inner.statusJson(false, FoxFailurePolicy.E_UPSTREAM)
                return FoxEngineReply(false, j, "${FoxFailurePolicy.E_UPSTREAM}: dns")
            }
            val r = inner.start(session)
            if (r.ok && FoxCoreStatus.parse(r.json)?.running == true) FoxPortGuard.arm(this, port)
            return r
        }

        override fun stop(): FoxEngineReply {
            FoxPortGuard.release(this, FoxPortGuard.Release.STOP)
            return inner.stop()
        }

        override fun refresh(request: FoxRefreshRequest): FoxEngineReply {
            refreshes += request
            if (refreshFails && request.networkChanged) {
                inner.lastError = FoxFailurePolicy.E_UPSTREAM to "no_network"
                return FoxEngineReply(false, inner.statusJson(false, FoxFailurePolicy.E_UPSTREAM), "${FoxFailurePolicy.E_UPSTREAM}: dns")
            }
            return inner.refresh(request)
        }

        override fun sessionEnded() {
            sessionEndedCalls++
            FoxPortGuard.release(this, FoxPortGuard.Release.CORE_STOPPED)
        }
    }

    class FakeFollower : FoxSessionFollower {
        var starts = mutableListOf<FoxUnderlay?>()
        var stops = 0
        val running get() = starts.size > stops
        override fun start(initial: FoxUnderlay?) { starts += initial }
        override fun stop() { stops++ }
    }

    private val wifiV4 = FoxUnderlay(present = true, transport = "wifi", nativeV4 = true, validated = true, handle = 100, linkKey = "w1")
    private val mobileV6NoClat = FoxUnderlay(present = true, transport = "cellular", globalV6 = true, validated = true, handle = 200, linkKey = "m1")

    private var current: FoxUnderlay? = wifiV4
    private val followers = mutableListOf<FakeFollower>()
    private var sink: ((FoxNetDecision, FoxUnderlay) -> Unit)? = null
    private val memory = FoxDnsMemory()

    private fun net() = FoxGuardianNet(
        underlay = { current },
        dnsMemory = memory,
        server = "127.0.0.1:9",
        startTimeoutMs = 1000,
        followerFactory = { _, s -> sink = s; FakeFollower().also { followers += it } },
    )

    private fun guardianOf(cfg: Map<*, *>) = cfg["guardian"] as Map<*, *>

    @Test fun w01_startOptionsComeFromTheBuilder_dualDoh_noFallback_ackOptInFromCapability() {
        val core = GuardedCore(FakeCore())
        val e = FoxGuardianEngine(core, vault(), net()) { logs += it }
        val r = e.start()
        assertTrue("$r", r is FoxGuardianEngine.Result.Ok)
        val g = guardianOf(core.inner.configs.single())
        assertEquals(FoxNetPlanner.DOH_DUAL, g["dns"])
        assertNull("IPv4 Wi-Fi: no plaintext system fallback", g["dns_system_fallback"])
        assertEquals(true, g["credential_ack"])
        assertEquals("127.0.0.1:9", g["server"])
        assertEquals(Tokens.refresh(1), (g["credential"] as Map<*, *>)["refresh_token"])
    }

    @Test fun w02_coreWithoutCapability_neverSeesCredentialAck() {
        val core = GuardedCore(FakeCore(capability = false))
        val e = FoxGuardianEngine(core, vault(), net())
        assertTrue(e.start() is FoxGuardianEngine.Result.Ok)
        assertFalse(guardianOf(core.inner.configs.single()).containsKey("credential_ack"))
    }

    @Test fun w03_ipv6OnlyWithoutClat_startsWithSystemFallback() {
        current = mobileV6NoClat
        val core = GuardedCore(FakeCore())
        val n = net()
        assertTrue(FoxGuardianEngine(core, vault(), n).start() is FoxGuardianEngine.Result.Ok)
        assertEquals(true, guardianOf(core.inner.configs.single())["dns_system_fallback"])
        assertEquals(FoxNetPlanner.REASON_V6_NO_CLAT, n.plan?.reason)
    }

    @Test fun w04_dohFailureAtStart_isRemembered_nextStartOnThatNetworkFallsBack() {
        val core = GuardedCore(FakeCore()).apply { startNoNetwork = true }
        val n = net()
        val e = FoxGuardianEngine(core, vault(), n)
        val r = e.start()
        assertTrue("$r", r is FoxGuardianEngine.Result.Failed)
        assertTrue("DoH failure recorded for this network", memory.dohFailed(wifiV4))
        assertTrue("no follower for a failed start", followers.isEmpty())
        assertTrue("no guard for a failed start", FoxPortGuard.snapshot().armedPorts.isEmpty())
        core.startNoNetwork = false
        assertTrue(e.start() is FoxGuardianEngine.Result.Ok)
        assertEquals(true, guardianOf(core.inner.configs.last())["dns_system_fallback"])
        assertEquals(FoxNetPlanner.REASON_DOH_FAILED, n.plan?.reason)
        // other network: no memory
        assertFalse(memory.dohFailed(mobileV6NoClat.copy(globalV6 = false, nativeV4 = true)))
    }

    @Test fun w05_followerStartsAfterStart_onTheStartUnderlay_andStopsOnStop_guardFollows() {
        val core = GuardedCore(FakeCore())
        val n = net()
        val e = FoxGuardianEngine(core, vault(), n)
        assertTrue(e.start() is FoxGuardianEngine.Result.Ok)
        assertEquals(1, followers.size)
        assertEquals(listOf<FoxUnderlay?>(wifiV4), followers[0].starts)
        assertTrue(followers[0].running)
        assertEquals(listOf(FoxPorts.FOX_SOCKS), FoxPortGuard.snapshot().armedPorts)
        assertTrue(e.stop() is FoxGuardianEngine.Result.Ok)
        assertFalse(followers[0].running)
        assertNull(n.plan)
        assertEquals(emptyList<Int>(), FoxPortGuard.snapshot().armedPorts)
        assertEquals(FoxPortGuard.Release.STOP, FoxPortGuard.snapshot().lastRelease)
    }

    @Test fun w06_signOut_stopsFollower_releasesGuard() {
        val core = GuardedCore(FakeCore())
        val e = FoxGuardianEngine(core, vault(), net())
        assertTrue(e.start() is FoxGuardianEngine.Result.Ok)
        e.signOut()
        assertFalse(followers.single().running)
        assertTrue(FoxPortGuard.snapshot().armedPorts.isEmpty())
    }

    @Test fun w07_coreEndsTheSessionItself_tickReleasesGuard_andStopsFollower() {
        val core = GuardedCore(FakeCore())
        val e = FoxGuardianEngine(core, vault(), net()) { logs += it }
        assertTrue(e.start() is FoxGuardianEngine.Result.Ok)
        core.inner.running = false // fatal upstream error: the core stopped on its own
        e.tick()
        assertEquals(1, core.sessionEndedCalls)
        assertFalse(followers.single().running)
        assertEquals(FoxPortGuard.Release.CORE_STOPPED, FoxPortGuard.snapshot().lastRelease)
        assertTrue(FoxPortGuard.snapshot().armedPorts.isEmpty())
        e.tick()
        assertEquals("only once", 1, core.sessionEndedCalls)
    }

    @Test fun w08_foxDiedDuringTick_followerStops_noCoreEndedCall() {
        val g = GuardedCore(FakeCore())
        val dying = object : FoxEngineCore by g {
            var dead = false
            override fun status(): FoxEngineReply = if (dead) FoxEngineReply(false, null, "E_IPC: :fox died", serviceDied = true) else g.status()
            override fun start(session: FoxSession) = g.start(session)
            override fun stop() = g.stop()
            override fun sessionEnded() = g.sessionEnded()
        }
        val e = FoxGuardianEngine(dying, vault(), net())
        assertTrue(e.start() is FoxGuardianEngine.Result.Ok)
        dying.dead = true
        assertTrue(e.tick() is FoxGuardianEngine.Result.Failed)
        assertFalse(followers.single().running)
        assertEquals("FoxCoreClient releases on death itself", 0, g.sessionEndedCalls)
    }

    @Test fun w09_networkSwitch_refreshDecision_sendsNetworkChanged_andRecordsMemory() {
        val core = GuardedCore(FakeCore())
        val e = FoxGuardianEngine(core, vault(), net()) { logs += it }
        assertTrue(e.start() is FoxGuardianEngine.Result.Ok)
        val other = wifiV4.copy(handle = 101, linkKey = "w2")
        val decision = FoxNetworkPolicy(memory = memory).onChange(wifiV4, other, FoxNetPlanner.dns(wifiV4), 10_000)
        assertEquals(FoxNetAction.REFRESH, decision.action)
        sink!!.invoke(decision, other)
        assertTrue(core.refreshes.single().networkChanged)
        // a DoH failure on the refresh is remembered for THAT network
        core.refreshFails = true
        val r = e.onNetworkChange(FoxNetDecision(FoxNetAction.REFRESH, "switched"), other)
        assertTrue("$r", r is FoxGuardianEngine.Result.Failed)
        assertTrue(memory.dohFailed(other))
        assertFalse(memory.dohFailed(wifiV4))
    }

    @Test fun w10_restartDecision_stopsAndStartsWithTheFallback_newFollower() {
        val core = GuardedCore(FakeCore())
        val n = net()
        val e = FoxGuardianEngine(core, vault(), n)
        assertTrue(e.start() is FoxGuardianEngine.Result.Ok)
        current = mobileV6NoClat
        val d = FoxNetworkPolicy(memory = memory).onChange(wifiV4, mobileV6NoClat, n.plan, 10_000)
        assertEquals(FoxNetAction.RESTART, d.action)
        val r = e.onNetworkChange(d, mobileV6NoClat)
        assertTrue("$r", r is FoxGuardianEngine.Result.Ok)
        assertEquals(2, core.inner.configs.size)
        assertEquals(true, guardianOf(core.inner.configs[1])["dns_system_fallback"])
        assertEquals(2, followers.size)
        assertFalse(followers[0].running)
        assertTrue(followers[1].running)
        assertEquals(listOf<FoxUnderlay?>(mobileV6NoClat), followers[1].starts)
        assertEquals(listOf(FoxPorts.FOX_SOCKS), FoxPortGuard.snapshot().armedPorts)
        assertEquals("credential persisted before the restart, nothing lost", Tokens.refresh(1), opened.single().read()?.token)
    }

    @Test fun w11_decisionsWithoutSession_doNothing() {
        val core = GuardedCore(FakeCore())
        val e = FoxGuardianEngine(core, vault(), net())
        assertNull(e.onNetworkChange(FoxNetDecision(FoxNetAction.REFRESH, "switched"), wifiV4))
        assertTrue(core.refreshes.isEmpty())
        assertTrue(e.start() is FoxGuardianEngine.Result.Ok)
        assertTrue(e.stop() is FoxGuardianEngine.Result.Ok)
        assertNull(e.onNetworkChange(FoxNetDecision(FoxNetAction.RESTART, "late"), mobileV6NoClat))
        assertEquals(1, core.inner.configs.size)
    }

    @Test fun w12_noUnderlayYet_startsEncryptedDualDoh_andNoSecretInLogsOrPlan() {
        current = null
        val core = GuardedCore(FakeCore())
        val n = net()
        val e = FoxGuardianEngine(core, vault(), n) { logs += it }
        assertTrue(e.start() is FoxGuardianEngine.Result.Ok)
        assertEquals(FoxNetPlanner.REASON_NO_NETWORK, n.plan?.reason)
        assertEquals(listOf<FoxUnderlay?>(null), followers.single().starts)
        val texts = logs + listOf(n.plan.toString(), e.toString())
        for (t in texts) assertFalse(t, t.contains(Tokens.refresh(1)))
    }
}
