package com.chakcaad.aethone.shield

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import com.chakcaad.aethone.shield.LoopbackSession.Probe as P
import com.chakcaad.aethone.shield.LoopbackSession.Reach as R

/// Family Shield phase 2.1: real-core loopback guards — the status rule that
/// a listener is guarded only from runtime evidence (a guard in force AND a
/// refused foreign-process probe), and the zeptun credential lines.
class ShieldPhase21Test {
    private fun st(vararg l: ShieldStatus.Listener) = ShieldStatus.compute(
        ShieldStatus.Inputs(enabled = true, tunnelUp = true, snapshotLive = true, listeners = l.toList()),
    )

    @Test fun guardedNeedsAGuardAndARefusedForeignProbe() {
        assertTrue(LoopbackSession.guarded(true, "own-process", P.RESET))
        assertTrue(LoopbackSession.guarded(true, "secret", P.AUTH_REQUIRED))
        assertTrue(LoopbackSession.guarded(true, "own-process+secret", P.OTHER))
        // a declared guard whose listener still answers no-auth is exposed
        assertFalse(LoopbackSession.guarded(true, "own-process", P.ANSWERED_NO_AUTH))
        // no runtime guard (an unpatched core that happens to reset) is exposed
        assertFalse(LoopbackSession.guarded(true, null, P.RESET))
        // a probe that could not run is never evidence
        assertFalse(LoopbackSession.guarded(true, "secret", P.UNAVAILABLE))
        assertFalse(LoopbackSession.guarded(true, "secret", null))
        assertFalse(LoopbackSession.guarded(false, "secret", P.AUTH_REQUIRED))
    }

    @Test fun statusIsProtectedOnlyWhenEveryListeningPortIsGuarded() {
        val aether = ShieldStatus.Listener(1819, true, true, "own-process+secret", "reset", "socks5")
        val psiChild = ShieldStatus.Listener(40123, true, true, "secret", "auth-required", "psiphon child socks5")
        val forward = ShieldStatus.Listener(1821, true, true, "own-process", "reset", "psiphon socks5")
        assertEquals(ShieldStatus.State.PROTECTED, st(aether, psiChild, forward).state)
        val lanternOpen = ShieldStatus.Listener(1822, true, false, null, "answered-no-auth", "lantern")
        val r = st(aether, psiChild, forward, lanternOpen)
        assertEquals(ShieldStatus.State.DEGRADED, r.state)
        assertEquals(listOf("local-socks-exposed:1822"), r.reasons)
        // the Psiphon child's random port is reported like any other listener
        val childOpen = psiChild.copy(guarded = false, guard = null, probe = "answered-no-auth")
        assertEquals(listOf("local-socks-exposed:40123"), st(aether, childOpen).reasons)
    }

    // ---------------------------------------------- fix loop 2 (run 46184976781)

    private fun stP(ports: List<Int>, unreadable: Boolean = false, vararg l: ShieldStatus.Listener) = ShieldStatus.compute(
        ShieldStatus.Inputs(enabled = true, tunnelUp = true, snapshotLive = true, listeners = l.toList(),
            tunnelPorts = ports, declarationsUnreadable = unreadable),
    )

    private fun down(port: Int, kind: String) = ShieldStatus.Listener(port, false, false, null, null, kind)

    @Test fun tunUpWithNoCoreListenerIsNeverProtected() {
        // exactly what psiphon-chain reported: TUN up on 1821, the core gone,
        // no listener at all -> was "protected reasons=[]"
        val none = arrayOf(down(1819, "aether"), down(1820, "tor"), down(1821, "psiphon"), down(1822, "lantern"))
        val r = stP(listOf(1821), false, *none)
        assertEquals(ShieldStatus.State.DEGRADED, r.state)
        assertEquals(listOf("tunnel-core-down:1821"), r.reasons)
        // a tunnel port missing from the probed set is not "up" either
        assertEquals(listOf("tunnel-core-down:4000"), stP(listOf(4000), false, *none).reasons)
        // the core serving the tunnel port, guarded -> protected
        val up = ShieldStatus.Listener(1821, true, true, "own-process", "reset", "psiphon socks5")
        assertEquals(ShieldStatus.State.PROTECTED, stP(listOf(1821), false, down(1819, "aether"), up).state)
    }

    @Test fun unknownListenerStateOrUnreadableDeclarationsAreNeverProtected() {
        val unknown = ShieldStatus.Listener(1819, false, false, null, null, "aether", unknown = true)
        val r = stP(emptyList(), false, unknown)
        assertEquals(ShieldStatus.State.DEGRADED, r.state)
        assertEquals(listOf("local-socks-unknown:1819"), r.reasons)
        // unknown on the tunnel port: reported once, as unknown (not "down")
        assertEquals(listOf("local-socks-unknown:1819"), stP(listOf(1819), false, unknown).reasons)
        val ok = ShieldStatus.Listener(1819, true, true, "own-process+secret", "reset", "socks5")
        val u = stP(listOf(1819), true, ok)
        assertEquals(ShieldStatus.State.DEGRADED, u.state)
        assertEquals(listOf("listener-declarations-unreadable"), u.reasons)
    }

    @Test fun reachabilityIsFailClosed() {
        assertEquals(R.CLOSED, LoopbackSession.reachOfError(java.net.ConnectException("failed to connect to /127.0.0.1 (port 1819): isConnected failed: ECONNREFUSED (Connection refused)")))
        assertEquals(R.CLOSED, LoopbackSession.reachOfError(java.net.ConnectException("Connection refused")))
        // no ::1 on this device: nothing can listen there
        assertEquals(R.CLOSED, LoopbackSession.reachOfError(java.net.NoRouteToHostException("connect failed: ENETUNREACH (Network is unreachable)")))
        assertEquals(R.CLOSED, LoopbackSession.reachOfError(java.net.SocketException("bind failed: EADDRNOTAVAIL (Cannot assign requested address)")))
        // a timeout (full backlog / stalled) or anything unexpected is UNKNOWN, never "not listening"
        assertEquals(R.UNKNOWN, LoopbackSession.reachOfError(java.net.SocketTimeoutException("failed to connect after 400ms")))
        assertEquals(R.UNKNOWN, LoopbackSession.reachOfError(SecurityException("denied")))
        assertEquals(R.UNKNOWN, LoopbackSession.reachOfError(java.net.ConnectException("EPERM (Operation not permitted)")))
        assertEquals(R.LISTENING, LoopbackSession.combine(listOf(R.CLOSED, R.LISTENING)))
        assertEquals(R.LISTENING, LoopbackSession.combine(listOf(R.UNKNOWN, R.LISTENING)))
        assertEquals(R.CLOSED, LoopbackSession.combine(listOf(R.CLOSED, R.CLOSED)))
        assertEquals(R.UNKNOWN, LoopbackSession.combine(listOf(R.CLOSED, R.UNKNOWN)))
        assertEquals(R.UNKNOWN, LoopbackSession.combine(emptyList()))
        assertEquals(listOf("127.0.0.1", "::1"), LoopbackSession.LOOPBACKS)
    }

    @Test fun aStalledProbeIsNoEvidence() {
        val none = ByteArray(16)
        // nc had to be killed: connected, no answer, no reset (a held listener)
        assertEquals(P.NO_ANSWER, LoopbackSession.classify(0, none, -1, killed = true))
        assertFalse(P.NO_ANSWER.refused)
        assertFalse(LoopbackSession.guarded(true, "own-process", P.NO_ANSWER))
        assertEquals(P.RESET, LoopbackSession.classify(0, none, 1, killed = false))
        assertEquals(P.UNAVAILABLE, LoopbackSession.classify(0, none, 127, killed = false))
        val noAuth = ByteArray(16).also { it[0] = 5; it[1] = 0 }
        assertEquals(P.ANSWERED_NO_AUTH, LoopbackSession.classify(2, noAuth, 0, killed = true))
        val authReq = ByteArray(16).also { it[0] = 5; it[1] = 0xff.toByte() }
        assertEquals(P.AUTH_REQUIRED, LoopbackSession.classify(2, authReq, 0, killed = false))
    }

    @Test fun declarationsParseFailClosed() {
        val ok = LoopbackSession.parseDeclared(
            """{"pid":42,"listeners":[{"port":1819,"kind":"socks5","guard":"own-process+secret"},{"port":40123,"kind":"psiphon child socks5","guard":"secret"}]}""", 42)
        assertEquals(listOf(1819, 40123), ok!!.map { it.port })
        assertEquals("secret", ok[1].guard)
        // another process's file: nothing of ours is declared
        assertEquals(emptyList<LoopbackSession.Declared>(), LoopbackSession.parseDeclared("""{"pid":7,"listeners":[{"port":1819,"guard":"x"}]}""", 42))
        // malformed / truncated / missing guard -> unreadable (null), never "nothing declared"
        assertEquals(null, LoopbackSession.parseDeclared("""{"pid":42,"listeners":[{"port":1819""", 42))
        assertEquals(null, LoopbackSession.parseDeclared("""{"pid":42}""", 42))
        assertEquals(null, LoopbackSession.parseDeclared("""{"pid":42,"listeners":[{"port":1819,"kind":"socks5"}]}""", 42))
        assertEquals(null, LoopbackSession.parseDeclared("""{"pid":42,"listeners":[{"port":0,"guard":"secret"}]}""", 42))
    }

    @Test fun aetherEnvInventoryMatchesTheDartList() {
        // the self-test receiver clears the same inventory the app's Dart path does
        var dir: java.io.File? = java.io.File("").absoluteFile
        var dart: java.io.File? = null
        while (dir != null && dart == null) {
            dart = java.io.File(dir, "lib/connection/aether_env.dart").takeIf { it.isFile }
            dir = dir.parentFile
        }
        val names = Regex("^  '(AETHER_[A-Z0-9_]+)',", RegexOption.MULTILINE)
            .findAll(dart!!.readText()).map { it.groupValues[1] }.toList()
        assertEquals(names, AetherEnv.VARS)
        assertTrue("AETHER_LOOPBACK_GATE" in AetherEnv.VARS)
        assertTrue("AETHER_PSIPHON" in AetherEnv.VARS && "AETHER_TOR" in AetherEnv.VARS)
    }

    @Test fun zeptunCredentialLines() {
        val secret = "ab".repeat(32)
        val lines = SocksAuth.tomlLines(SocksAuth.Credentials(LoopbackSession.USER, secret))
        assertEquals("username = \"aethone\"\npassword = \"$secret\"", lines)
        assertEquals("", SocksAuth.tomlLines(null))
    }
}
