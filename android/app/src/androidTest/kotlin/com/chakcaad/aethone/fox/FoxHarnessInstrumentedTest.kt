package com.chakcaad.aethone.fox

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.Process
import android.util.Log
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.chakcaad.aethone.AethoneVpnService
import com.chakcaad.aethone.fox.channel.FoxChannel
import com.chakcaad.aethone.fox.vault.StoredCredential
import com.chakcaad.aethone.fox.vault.VaultState
import com.chakcaad.aethone.net.ProtectionPolicy
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Assume.assumeTrue
import org.junit.BeforeClass
import org.junit.FixMethodOrder
import org.junit.Rule
import org.junit.rules.Timeout
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters
import java.io.File
import java.net.InetSocketAddress
import java.net.Socket
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

/// M4.5 (docs/M4.5-LOCAL-TESTS.md) — F5 + F7 + data plane on the emulator,
/// with a HARNESS build of the core (AETHONE-fox-core m4.5-harness, build tag
/// foxharness: control plane + upstream trust pinned to a loopback fake
/// Mozilla, capability test_harness) and the fakemozilla binary the CI job
/// runs from the device shell on 127.0.0.1:18443/18444/18445.
///
/// Every row talks ONLY to loopback: the harness core's control-plane
/// transport dials 127.0.0.1:18443 whatever host it names, its upstream TLS
/// trusts only the per-run test CA, the Guardian server is 127.0.0.1:18444,
/// DoH is a dead loopback address. The CI also keeps the airplane barrier
/// (netbarrier=1, re-checked here). Tokens are synthetic (FMOCK-…) and only
/// their fingerprints are ever compared, logged or written to the results.
///
/// The path exercised is the app's own: `aethone/fox` channel (real
/// FoxChannel + StandardMethodCodec) → FoxEngineOwner → FoxEngineAdapter →
/// FoxGuardianEngine (TAKE → vault PENDING → COMMIT → ACK) → FoxCoreClient →
/// :fox → the harness core; the TUN rows go AethoneVpnService (zeptun x86_64,
/// TCP-only, Fox credentials) → 1824 → core → fake proxy.
///
/// Runs only with `-e harness 1`; without it every row is skipped (assume).
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class FoxHarnessInstrumentedTest {
    /// Every row is hard-bounded: a hang in one row (a blocked shell probe,
    /// a main-looper stall) fails THAT row and the run goes on. Run
    /// 52493673471 had no bound and hung 92 min inside one row.
    @get:Rule val rowTimeout: Timeout = Timeout.builder().withTimeout(300, TimeUnit.SECONDS).withLookingForStuckThread(true).build()

    companion object {
        const val TAG = "AethoneFoxHarness"
        const val CP = 18443
        const val PROXY = 18444
        const val CTL = 18445
        const val RESULTS = "fox-harness-results.json"
        val ctx: Context get() = ApplicationProvider.getApplicationContext()
        val owner: FoxEngineOwner get() = FoxEngineOwner.get(ctx)
        lateinit var messenger: FoxEngineWiringInstrumentedTest.RecordingMessenger
        val results = JSONObject()

        fun harnessOrSkip() {
            assumeTrue("harness=1 not passed", InstrumentationRegistry.getArguments().getString("harness") == "1")
        }

        @BeforeClass @JvmStatic fun setUp() {
            if (InstrumentationRegistry.getArguments().getString("harness") != "1") return
            messenger = FoxEngineWiringInstrumentedTest.RecordingMessenger()
            FoxChannel.register(ctx, messenger)
        }

        fun fp(token: String): String = MessageDigest.getInstance("SHA-256").digest(token.toByteArray()).take(6).joinToString("") { "%02x".format(it) }

        /// Raw HTTP/1.0 to the fake's control endpoint (a raw socket: the app's
        /// cleartext policy only governs HTTP stacks; this is loopback-only).
        fun ctl(method: String, path: String): String {
            Socket().use { s ->
                s.connect(InetSocketAddress("127.0.0.1", CTL), 3000)
                s.soTimeout = 10_000
                s.getOutputStream().write("$method $path HTTP/1.0\r\nHost: 127.0.0.1\r\nContent-Length: 0\r\n\r\n".toByteArray())
                val all = s.getInputStream().readBytes().toString(Charsets.UTF_8)
                val head = all.substringBefore("\r\n")
                if (!head.contains(" 200 ")) error("ctl $method $path -> $head")
                return all.substringAfter("\r\n\r\n")
            }
        }

        fun state(): JSONObject = JSONObject(ctl("GET", "/state"))
        fun knob(q: String) = ctl("POST", "/knob?$q")

        /// Shell (uid 2000) command — routed by the VPN like any other app.
        fun sh(cmd: String): String {
            val pfd = InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(cmd)
            return ParcelFileDescriptor.AutoCloseInputStream(pfd).use { it.readBytes().toString(Charsets.UTF_8) }
        }

        @Suppress("UNCHECKED_CAST")
        fun map(v: Any?): Map<String, Any?> = v as Map<String, Any?>

        fun listening1824(): Boolean = try {
            Socket().use { it.connect(InetSocketAddress("127.0.0.1", 1824), 1500); true }
        } catch (_: Exception) {
            false
        }

        fun foxPid(): Int? = ctx.getSystemService(ActivityManager::class.java).runningAppProcesses
            ?.firstOrNull { it.processName == ctx.packageName + ":fox" }?.pid

        fun vaultReady(): VaultState.Ready = owner.vaultForTest().state() as? VaultState.Ready ?: error("vault not ready: ${owner.vaultForTest().state()}")
        fun vaultFp(): String = fp(owner.vaultForTest().read()!!.token)

        fun waitFor(what: String, ms: Long, cond: () -> Boolean) {
            val end = System.currentTimeMillis() + ms
            while (System.currentTimeMillis() < end) {
                if (runCatching(cond).getOrDefault(false)) return
                Thread.sleep(250)
            }
            fail("timed out after ${ms}ms waiting for: $what")
        }

        fun record(key: String, v: Any?) {
            results.put(key, v ?: JSONObject.NULL)
            File(ctx.filesDir, RESULTS).writeText(results.toString(2))
            Log.i(TAG, "result $key=$v") // fingerprints/flags only
        }

        fun testUpstream() = FoxEngineOwner.TestUpstream(
            endpoint = "https://guardian.harness.invalid", server = "127.0.0.1:$PROXY",
            accessToken = null, dns = listOf("https://127.0.0.1:9/dns-query"), startTimeoutMs = 30_000, connectTimeoutMs = 8_000,
        )

        fun freshOwnerWithHarness() {
            assertTrue(FoxFeature.setEnabled(ctx, true))
            owner.resetForTest()
            assertTrue(owner.setTestUpstream(testUpstream()))
        }

        fun startViaChannel(): Map<String, Any?> = map(messenger.call("start", null, 150))

        fun mockSignIn(): String {
            val j = JSONObject(ctl("POST", "/signin"))
            return j.getString("refresh_token") // synthetic FMOCK token; never logged
        }

        fun assertNoTokenIn(where: String, v: Any?) {
            val s = v.toString()
            assertFalse("$where leaks a synthetic token", s.contains("FMOCK-refresh") || s.contains("FMOCK-access"))
        }

        /// A second client of the same :fox (same uid; the service accepts
        /// several) to send FoxRefresh{renew} the way the owner's renew would.
        fun renewViaSecondClient(): Boolean {
            val c2 = FoxCoreClient(ctx)
            try {
                if (!c2.bind()) return false
                if (!c2.load().ok) return false
                return c2.refresh(FoxRefreshRequest(renew = true)).ok
            } finally {
                runCatching { c2.close() }
            }
        }

        fun records(kind: String): List<JSONObject> {
            val a: JSONArray = state().getJSONArray(kind)
            return (0 until a.length()).map { a.getJSONObject(it) }
        }
    }

    // ------------------------------------------------------------ F5 -----

    @Test fun h00_preconditions_barrier_mock_harnessCore() {
        harnessOrSkip()
        FoxEngineWiringInstrumentedTest.barrierOrSkip()
        val h = JSONObject(ctl("GET", "/health"))
        assertEquals(true, h.getBoolean("ok"))
        assertEquals("127.0.0.1:$CP", h.getString("cp"))
        // the bound :fox must be the HARNESS core (capability test_harness) —
        // loaded through the app's own contract check (debuggable build)
        assertTrue(FoxFeature.setEnabled(ctx, true))
        owner.resetForTest()
        val c = FoxCoreClient(ctx)
        try {
            assertTrue("bind :fox", c.bind())
            val l = c.load()
            assertTrue("load: ${l.error}", l.ok)
            val lj: String = l.json ?: error("load reply without json")
            assertTrue("loaded core is the harness build: $lj", lj.contains(FoxBundledCore.CAP_TEST_HARNESS))
            assertTrue(lj.contains(FoxBundledCore.EXPECTED_VERSION))
        } finally {
            runCatching { c.close() }
        }
        ctl("POST", "/reset-records")
        record("h00", "ok")
    }

    @Test fun h01_mockSignIn_credentialToVault_pendingThenCommit() {
        harnessOrSkip()
        knob("rotate=1&revoke=0&access_ttl=4&pass_ttl=3600&oauth_status=0&guardian_status=0&proxy_status=0")
        val vault = owner.vaultForTest()
        vault.wipe()
        assertTrue(vault.state() is VaultState.Empty)
        val tok = mockSignIn()
        val ticket = vault.beginRotation(StoredCredential(StoredCredential.Kind.REFRESH, tok))
        // PENDING is not yet the committed credential
        assertNull("pending must not be readable as committed", vault.read())
        val st = vault.commit(ticket)
        assertTrue("$st", st is VaultState.Ready)
        assertEquals(fp(tok), vaultFp())
        assertEquals(state().getString("latest_refresh_fp"), vaultFp())
        record("h01_vault_generation", (st as VaultState.Ready).generation)
        record("h01_signin_fp", fp(tok))
    }

    @Test fun h02_start_success_rotationTaken_vaultCommitted_acked() {
        harnessOrSkip()
        FoxEngineWiringInstrumentedTest.barrierOrSkip()
        freshOwnerWithHarness()
        val gen0 = vaultReady().generation
        val fp0 = vaultFp()
        val r = startViaChannel()
        assertEquals("$r", true, r["ok"])
        assertEquals(1824L, r["port"])
        assertTrue("1824 listening", listening1824())
        assertNotNull(FoxEngineOwner.tunnelCredentials(1824))
        assertTrue("guard armed on 1824: ${FoxPortGuard.snapshot()}", 1824 in FoxPortGuard.snapshot().armedPorts)
        // FxA rotated the refresh token during START: TAKE -> vault PENDING -> COMMIT -> ACK
        waitFor("vault holds the rotated token and the core counts it acked", 20_000) {
            val cs = map(map(messenger.call("status"))["credential"])
            vaultFp() == state().getString("latest_refresh_fp") && vaultFp() != fp0 && cs["unacked"] == false && cs["acked_gen"] == cs["gen"]
        }
        assertTrue(vaultReady().generation > gen0)
        val s = state()
        assertTrue("rotations=${s.getInt("rotations")}", s.getInt("rotations") >= 1)
        assertEquals("no unexpected control-plane request", 0, s.getInt("unexpected_requests"))
        val recs = records("records")
        val oauth = recs.filter { it.optString("path") == "/v1/oauth/token" }
        val pass = recs.filter { it.optString("path") == "/api/v1/fpn/token" }
        assertTrue("FxA refresh seen: $recs", oauth.isNotEmpty())
        assertTrue("Guardian pass seen", pass.isNotEmpty())
        assertEquals("api.accounts.firefox.com", oauth.first().getString("original_host"))
        assertEquals("refresh_token", oauth.first().getString("grant_type"))
        assertEquals("guardian.harness.invalid", pass.first().getString("original_host"))
        record("h02_oauth_client_id", oauth.first().optString("client_id"))
        record("h02_oauth_scope", oauth.first().optString("scope"))
        record("h02_user_agent", oauth.first().optString("user_agent"))
        record("h02_oauth_header_names", oauth.first().optJSONArray("header_names"))
        record("h02_guardian_header_names", pass.first().optJSONArray("header_names"))
        record("h02_vault_generation", vaultReady().generation)
        assertNoTokenIn("status", messenger.call("status"))
        assertNoTokenIn("owner log", owner.logLines.toList())
    }

    @Test fun h03_socksProbe_through1824_reachesFakeProxy_domainUnresolved() {
        harnessOrSkip()
        val p = map(messenger.call("probe"))
        assertEquals("$p", true, p["ok"])
        val c = records("connects").lastOrNull { it.optString("authority") == "${FoxSocksProbe.TRACE_HOST}:${FoxSocksProbe.TRACE_PORT}" }
        assertNotNull("the fake proxy saw the probe's CONNECT (domain, not an IP)", c)
        assertTrue(c!!.getBoolean("pass_ok"))
        assertEquals("GET ${FoxSocksProbe.TRACE_PATH} HTTP/1.1", c.getString("first_line"))
        record("h03_connect_proto", c.getInt("proto"))
        record("h03_connect_user_agent", c.optString("user_agent"))
    }

    @Test fun h04_renew_secondRotation_taken_committed_acked() {
        harnessOrSkip()
        val gen0 = vaultReady().generation
        val rot0 = state().getInt("rotations")
        // access_ttl=4 (h01): the renew needs FxA again -> rotation #2 (only after the ACK of #1)
        Thread.sleep(4_500)
        assertTrue("FoxRefresh{renew} accepted", renewViaSecondClient())
        waitFor("rotation #2 at the fake", 15_000) { state().getInt("rotations") > rot0 }
        waitFor("the owner's watch took, committed and acked rotation #2", 20_000) {
            val cs = map(map(messenger.call("status"))["credential"])
            vaultFp() == state().getString("latest_refresh_fp") && vaultReady().generation > gen0 && cs["unacked"] == false
        }
        record("h04_rotations", state().getInt("rotations"))
        record("h04_vault_generation", vaultReady().generation)
    }

    // ------------------------------------------------------------ F7 + data plane

    @Test fun h05_tun_tcpThroughTunTo1824ToCoreToFakeProxy_udpRefused_nothingOutside() {
        harnessOrSkip()
        assertNull("VPN consent pre-granted by the CI (appops ACTIVATE_VPN)", VpnService.prepare(ctx))
        val session = 700_000 + (System.currentTimeMillis() % 100_000).toInt()
        AethoneVpnService.noteStart(session)
        val i = Intent(ctx, AethoneVpnService::class.java)
            .putExtra(AethoneVpnService.EXTRA_PORT, 1824)
            .putExtra(AethoneVpnService.EXTRA_SESSION, session)
            .putExtra(AethoneVpnService.EXTRA_TCP_ONLY, true)
            .putExtra(AethoneVpnService.EXTRA_SOCKS_STRICT, true)
            .putExtra(AethoneVpnService.EXTRA_ANALYTICS_PROFILE, "fox")
        if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
        try {
            waitFor("the TUN session is up (zeptun on 1824)", 30_000) { AethoneVpnService.protection(ctx)["tunSession"] == true }
            record("h05_tun_up", true)
            // Which uid is the TUN client: the app's own uid is excluded from
            // its VPN (TunPlan addDisallowedApplication(self)), so the probes
            // run as the shell uid 2000 — the kernel's routing answer for uid
            // 2000 must name the TUN, otherwise every DP row below is moot.
            val route = sh("sh /data/local/tmp/foxdp.sh route 203.0.113.7")
            Log.i(TAG, "route evidence:\n$route")
            val uidLine = route.substringAfter("--- ip route get 203.0.113.7 uid 2000").substringBefore("---").trim()
            record("h05_route_uid2000", uidLine.take(200))
            record("h05_shell_id", route.lineSequence().firstOrNull()?.take(120))
            // a kernel answer naming another device = the shell bypasses the
            // VPN (hard fail); no answer at all (ip denied) = decided by DP1 below
            if (uidLine.contains(" dev ")) assertTrue("uid 2000 is routed into the TUN (else the shell is not a TUN client): $uidLine", uidLine.contains("tun"))
            // DP1: TCP from another uid (shell) -> TUN -> zeptun -> 1824 (Fox RFC 1929) -> core -> fake proxy
            var out = ""
            waitFor("an HTTP request through the TUN reached the fake proxy", 30_000) {
                out = sh("sh /data/local/tmp/foxdp.sh tcp 203.0.113.7 80")
                out.contains("FAKEMOZILLA-OK authority=203.0.113.7:80")
            }
            val c = records("connects").last { it.optString("authority") == "203.0.113.7:80" }
            assertTrue(c.getBoolean("pass_ok"))
            assertEquals("GET /foxdp HTTP/1.1", c.getString("first_line"))
            record("h05_dp_tcp", "ok proto=${c.getInt("proto")}")
            // DP2: a port the Guardian proxy does not carry is refused by the core (no CONNECT)
            val before22 = records("connects").count { it.optString("authority").endsWith(":22") }
            val o22 = sh("sh /data/local/tmp/foxdp.sh tcp 203.0.113.7 22")
            assertFalse(o22.contains("FAKEMOZILLA-OK"))
            assertEquals("no CONNECT for port 22", before22, records("connects").count { it.optString("authority").endsWith(":22") })
            record("h05_dp_port22", "refused before upstream")
            // DP3: UDP is refused at the TUN (tcpOnly) — nothing reaches the core or the fake
            // Count by TARGET, not in total: with the TUN up, other uids'
            // TCP (the image's Google services) also rides TUN -> 1824 ->
            // core -> fake proxy (run 52595520933: 25 extra CONNECTs to
            // *.googleapis.com, all answered by the fake, none dialled out).
            val nBefore = records("connects").size
            val u = sh("sh /data/local/tmp/foxdp.sh udp 203.0.113.9 443")
            assertFalse(u.contains("FAKEMOZILLA"))
            val all = records("connects")
            assertTrue("no CONNECT for the UDP target", all.none { it.optString("authority").startsWith("203.0.113.9") })
            assertTrue("no control-plane record mentions the UDP target", records("records").none { it.toString().contains("203.0.113.9") })
            record("h05_dp_udp", "no upstream request for 203.0.113.9 (${u.trim().replace("\n", " ").take(40)})")
            record("h05_other_uid_connects_during_udp_probe", all.size - nBefore)
            record("h05_other_uid_authorities", all.map { it.optString("authority") }.filterNot { it.startsWith("203.0.113.") || it.startsWith("www.cloudflare.com") }.distinct().sorted().joinToString(",").take(400))
            // DP4: a name -> the TUN's DNS -> zeptun -> the core CONNECTs by NAME (remote resolution)
            val outName = sh("sh /data/local/tmp/foxdp.sh tcp fox-dp.example 80")
            record("h05_dp_name", if (outName.contains("FAKEMOZILLA-OK authority=fox-dp.example:80")) "ok (remote name)" else "not observed: ${outName.take(80)}")
        } finally {
            AethoneVpnService.requestStop(ctx, ProtectionPolicy.StopKind.USER, session)
        }
        waitFor("the TUN is down", 20_000) { AethoneVpnService.protection(ctx)["tunSession"] != true }
        // DP5: with the TUN down the same request reaches nothing (barrier: no network)
        val after = sh("sh /data/local/tmp/foxdp.sh tcp 203.0.113.7 80")
        assertFalse("traffic must not reach anything outside the tunnel: $after", after.contains("FAKEMOZILLA-OK"))
        record("h05_dp_outside", "nothing reached without the TUN")
    }

    // ------------------------------------------------------------ lifecycle

    @Test fun h06_stop_listenerGone_vaultKeepsNewest() {
        harnessOrSkip()
        val fpBefore = state().getString("latest_refresh_fp")
        val s = map(messenger.call("stop"))
        assertEquals("$s", true, s["ok"])
        assertEquals(false, map(messenger.call("status"))["running"])
        assertFalse(listening1824())
        assertNull(FoxEngineOwner.tunnelCredentials(1824))
        assertTrue(FoxPortGuard.snapshot().armedPorts.isEmpty())
        assertEquals(fpBefore, vaultFp())
        record("h06_stop", "ok")
    }

    @Test fun h07_foxKilledMidSession_detected_noListener_vaultIntact_restartWorks() {
        harnessOrSkip()
        FoxEngineWiringInstrumentedTest.barrierOrSkip()
        assertEquals(true, startViaChannel()["ok"])
        val gen = vaultReady().generation
        val fpv = vaultFp()
        val pid = foxPid() ?: error(":fox not running")
        Process.killProcess(pid)
        waitFor("the owner saw :fox die", 20_000) { map(messenger.call("status"))["running"] == false }
        val st = map(messenger.call("status"))
        record("h07_end_code", st["code"])
        waitFor("nothing on 1824", 10_000) { !listening1824() }
        assertNull(FoxEngineOwner.tunnelCredentials(1824))
        assertTrue(FoxPortGuard.snapshot().armedPorts.isEmpty())
        assertEquals(gen, vaultReady().generation)
        assertEquals(fpv, vaultFp())
        // a new :fox instance, the vault token still valid (revoke=0)
        val r = startViaChannel()
        assertEquals("$r", true, r["ok"])
        assertNotEquals(pid, foxPid())
        assertEquals(true, map(messenger.call("stop"))["ok"])
        record("h07", "ok")
    }

    @Test fun h08_foxKilledBetweenRotationAndAck_characterized() {
        harnessOrSkip()
        FoxEngineWiringInstrumentedTest.barrierOrSkip()
        knob("rotate=1&revoke=1&access_ttl=4")
        freshOwnerWithHarness()
        val r = startViaChannel()
        assertEquals("$r", true, r["ok"])
        waitFor("start rotation acked", 20_000) { vaultFp() == state().getString("latest_refresh_fp") && map(map(messenger.call("status"))["credential"])["unacked"] == false }
        val fpAcked = vaultFp()
        val gen = vaultReady().generation
        Thread.sleep(4_500)
        val rot0 = state().getInt("rotations")
        // rotation inside the core (FxA revokes the old token on rotation: worst case),
        // then :fox dies before the owner's 5 s watch can TAKE it
        assertTrue(renewViaSecondClient())
        val pid = foxPid()!!
        Process.killProcess(pid)
        val rotated = state().getInt("rotations") > rot0
        waitFor("the owner saw :fox die", 20_000) { map(messenger.call("status"))["running"] == false }
        // the vault is consistent: either the previous committed token (rotation lost) or the newest (TAKE won)
        val v = vaultReady()
        val lost = vaultFp() == fpAcked && rotated
        record("h08_rotation_happened", rotated)
        record("h08_vault_kept", if (vaultFp() == state().getString("latest_refresh_fp")) "newest" else if (vaultFp() == fpAcked) "previous" else "OTHER")
        assertTrue("vault holds a token the run knows", vaultFp() == fpAcked || vaultFp() == state().getString("latest_refresh_fp"))
        assertTrue(v.generation >= gen)
        val r2 = startViaChannel()
        record("h08_restart", if (r2["ok"] == true) "ok" else "${r2["code"]}")
        if (lost) {
            // the rotated token died with :fox and FxA revoked the old one: the
            // restart must fail CLASSIFIED (auth), never crash or loop
            assertEquals("$r2", false, r2["ok"])
            assertEquals("$r2", "E_AUTH", r2["code"])
            // recovery = sign in again
            val t = mockSignIn()
            owner.vaultForTest().store(StoredCredential(StoredCredential.Kind.REFRESH, t))
            knob("revoke=0")
            freshOwnerWithHarness()
            assertEquals(true, startViaChannel()["ok"])
            record("h08_recovered_by_signin", true)
        } else {
            assertEquals("$r2", true, r2["ok"])
        }
        knob("revoke=0")
        assertNoTokenIn("owner log", owner.logLines.toList())
    }

    /// Leaves a RUNNING session behind; the instrumentation's end kills the
    /// app's processes. FoxHarnessRestartProbe (next `am instrument`) checks
    /// no adoption + vault consistency.
    @Test fun h09_leaveSessionRunning_forTheRestartProbe() {
        harnessOrSkip()
        if (map(messenger.call("status"))["running"] != true) assertEquals(true, startViaChannel()["ok"])
        waitFor("acked", 20_000) { map(map(messenger.call("status"))["credential"])["unacked"] == false }
        record("h09_vault_generation", vaultReady().generation)
        record("h09_vault_fp", vaultFp())
        record("h09_fox_pid", foxPid())
        record("h09_main_pid", Process.myPid())
        assertTrue(listening1824())
    }
}
