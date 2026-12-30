package com.chakcaad.aethone.fox.e2e

import com.chakcaad.aethone.fox.FoxCoreBuildPin
import com.chakcaad.aethone.fox.FoxCorePin
import com.chakcaad.aethone.fox.FoxCoreStatus
import com.chakcaad.aethone.fox.FoxCredential
import com.chakcaad.aethone.fox.FoxExchangeReply
import com.chakcaad.aethone.fox.FoxGuardianConfig
import com.chakcaad.aethone.fox.FoxSession
import com.chakcaad.aethone.fox.FoxSignInController
import com.chakcaad.aethone.fox.FoxSignInMarker
import com.chakcaad.aethone.fox.FoxSignInScheduler
import com.chakcaad.aethone.fox.FoxSignInUi
import com.chakcaad.aethone.fox.FoxTakenCredential
import com.chakcaad.aethone.fox.vault.CountingDirSync
import com.chakcaad.aethone.fox.vault.FakeCredentialCipher
import com.chakcaad.aethone.fox.vault.FoxAccountEvent
import com.chakcaad.aethone.fox.vault.FoxAccountMachine
import com.chakcaad.aethone.fox.vault.FoxAccountState
import com.chakcaad.aethone.fox.vault.FoxCredentialRotation
import com.chakcaad.aethone.fox.vault.FoxVault
import com.chakcaad.aethone.fox.vault.VaultDirSync
import com.chakcaad.aethone.fox.vault.VaultState
import com.chakcaad.aethone.shield.MiniJson
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.InetSocketAddress
import java.net.Socket
import java.net.URL
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/// M4.6.2 — HOST MOCK END-TO-END: Kotlin → JNI → the NEW core (Core API 2 rev
/// 2.2 + rev 2.3 draft) → loopback fake FxA/Guardian. Evidence type: "mock E2E
/// (host JVM)". It is NOT an Android, emulator, device or Mozilla result.
///
///   FoxSignInController + FoxWebChannelGate + FoxBrowserSignIn + FoxCredentialRotation
///   + FoxVault (real file vault, FakeCredentialCipher instead of the Keystore)
///   → FoxPipeSignInCore (FoxCoreClient semantics, pipe instead of Binder)
///   → child JVM FoxHostFoxProcess (FoxCoreService semantics: load contract with the
///     dev-api2 FoxCoreBuildPin, :fox-side validation, guarded FoxNative)
///   → libfoxcore host build of AETHONE-fox-core c31813c4 (-tags foxjni,foxharness)
///   → fakemozilla (cmd/fakemozilla, 127.0.0.1 only, per-run test CA).
///
/// Simulated (stated, never claimed): the WebView/page (the WebChannel message is
/// handed to onPageMessage with the framework origin), Binder, the Keystore cipher,
/// Android process management (the child is SIGKILLed instead), TUN/VpnService.
///
/// Skipped (JUnit Assume, reported SKIPPED, never PASS) unless the runner sets
/// fox.e2e.hostlib, fox.e2e.ctl and fox.e2e.proxy (scripts/fox-api2-host-e2e.sh),
/// and only when this JVM was compiled with the dev-api2 FoxCoreBuildPin.
class FoxApi2HostE2ETest {
    @get:Rule val tmp = TemporaryFolder()
    @get:Rule val watch = object : org.junit.rules.TestWatcher() {
        override fun starting(d: org.junit.runner.Description) { println("E2E-START ${d.methodName} ${System.currentTimeMillis()}") }
        override fun failed(e: Throwable, d: org.junit.runner.Description) { println("E2E-FAIL ${d.methodName}: ${e.javaClass.simpleName}: ${e.message?.take(300)}") }
        override fun finished(d: org.junit.runner.Description) { println("E2E-END ${d.methodName} ${System.currentTimeMillis()}") }
    }
    /// ONE cipher per test: the Keystore key outlives a vault re-open, so the
    /// fake key must too (a fresh FakeCredentialCipher would read as KEY_MISSING).
    private val cipher = FakeCredentialCipher()

    private lateinit var core: FoxPipeSignInCore
    private lateinit var exec: ScheduledExecutorService
    private val logs = java.util.Collections.synchronizedList(mutableListOf<String>())
    private val uis = java.util.Collections.synchronizedList(mutableListOf<FoxSignInUi>())
    private val secrets = mutableListOf<String>()
    private val opened = mutableListOf<FoxVault>()
    private val vaultDir by lazy { File(tmp.root, "vault") }
    private val markerFile by lazy { File(tmp.root, "signin.marker") }
    private lateinit var childLog: File
    private var ctl = ""
    private var proxyAddr = ""
    private val sync = FailingSync()

    class FailingSync(@Volatile var failing: Boolean = false) : VaultDirSync {
        private val real = CountingDirSync()
        override fun sync(dir: File) { if (failing) throw IOException("disk full (simulated)"); real.sync(dir) }
    }

    companion object {
        const val EMAIL = "mock-user@fakemozilla.invalid"
        const val ORIGIN = "https://accounts.firefox.com"
        /// Records written by every row (read by the runner into the report).
        val evidence = java.util.Collections.synchronizedList(mutableListOf<String>())
    }

    @Before fun setUp() {
        val lib = System.getProperty("fox.e2e.hostlib")?.trim()
        assumeTrue("fox.e2e.hostlib not set (mock E2E runs only from scripts/fox-api2-host-e2e.sh)", !lib.isNullOrEmpty() && File(lib!!).isFile)
        assumeTrue("compiled without the dev-api2 FoxCoreBuildPin", FoxCoreBuildPin.PIN.channel == FoxCorePin.CHANNEL_DEV_API2)
        ctl = System.getProperty("fox.e2e.ctl")!!
        proxyAddr = System.getProperty("fox.e2e.proxy")!!
        childLog = File(System.getProperty("fox.e2e.childlog") ?: File(tmp.root, "child.log").path)
        core = FoxPipeSignInCore(File(lib), System.getProperty("java.class.path"), childLog)
        exec = Executors.newSingleThreadScheduledExecutor()
        fake("/reset-records")
        for (k in listOf("revoke", "session_invalid", "session_unverified", "status_delay_ms", "status_delay_once_ms", "status_drop", "status_malformed", "grant_delay_ms", "session_email_alt", "rotate", "oauth_status", "guardian_status")) knob(k, 0)
    }

    @After fun tearDown() {
        if (!::core.isInitialized) return
        runCatching { core.stop() }
        core.close()
        exec.shutdownNow()
        opened.forEach { runCatching { it.close() } }
        auditNoLeak()
    }

    // ------------------------------------------------------------ helpers --
    private fun fake(path: String, method: String = "GET"): String {
        val c = URL("http://$ctl$path").openConnection() as HttpURLConnection
        c.requestMethod = method; c.connectTimeout = 3000; c.readTimeout = 10000
        return c.inputStream.use { it.readBytes().toString(Charsets.UTF_8) }
    }
    private fun knob(k: String, v: Long) { fake("/knob?$k=$v") }
    private fun state(): Map<*, *> = MiniJson.parse(fake("/state"), 8) as Map<*, *>
    @Suppress("UNCHECKED_CAST")
    private fun records(): List<Map<*, *>> = (state()["records"] as? List<Map<*, *>>) ?: emptyList()
    private fun recs(path: String) = records().filter { it["path"] == path }
    private fun grants() = records().count { it["path"] == "/v1/oauth/token" && it["grant_type"] == "fxa-credentials" && it["status"] == 200L }
    private fun destroys() = records().count { it["path"] == "/v1/session/destroy" && it["status"] == 200L }
    private fun fp(t: String): String = MessageDigest.getInstance("SHA-256").digest(t.toByteArray()).take(6).joinToString("") { "%02x".format(it) }

    private fun sessionToken(): String {
        val b = ByteArray(32).also { SecureRandom().nextBytes(it) }
        return b.joinToString("") { "%02x".format(it) }.also { secrets += it }
    }

    private fun openVault() = FoxVault.open(vaultDir, cipher, sync).also { opened += it }

    private val scheduler = FoxSignInScheduler { delayMs, task -> exec.schedule({ try { task() } catch (t: Throwable) { logs += "task threw ${t.javaClass.simpleName}" } }, delayMs, TimeUnit.MILLISECONDS) }

    private fun controller(vault: FoxVault, signInCore: com.chakcaad.aethone.fox.FoxSignInCore = core): FoxSignInController {
        val machine = FoxAccountMachine().also { it.apply(FoxAccountEvent.RestoredFromVault(vault.state())) }
        return FoxSignInController(signInCore, vault, machine, FoxSignInMarker(markerFile), scheduler, { null }, { core.alive() && core.rawStatus()?.contains("\"running\"") == true }, System::currentTimeMillis, { logs += it })
            .also { c -> c.addListener { uis += it } }
    }

    private fun loginMsg(token: String, email: String = EMAIL) =
        """{"id":"account_updates","message":{"command":"fxaccounts:login","messageId":7,"data":{"sessionToken":"$token","uid":"0123456789abcdef0123456789abcdef","email":"$email","verified":true}}}"""

    private fun page(c: FoxSignInController, token: String, email: String = EMAIL): String? = c.onPageMessage(c.ui().attempt, ORIGIN, true, loginMsg(token, email))

    private fun await(c: FoxSignInController, ms: Long = 90_000, pred: (FoxSignInUi) -> Boolean = { it.terminal }): FoxSignInUi {
        val end = System.currentTimeMillis() + ms
        while (System.currentTimeMillis() < end) { val u = c.ui(); if (pred(u)) return u; Thread.sleep(50) }
        throw AssertionError("timeout waiting; ui=${c.ui()}")
    }

    private fun coreStatus(): FoxCoreStatus = FoxCoreStatus.parse(core.rawStatus())!!

    private fun row(id: String, result: String) { evidence += "$id | $result"; println("E2E-ROW $id | $result") }

    /// The spec §5 audit at the end of every row: no secret anywhere printable.
    private fun auditNoLeak() {
        val printed = logs + uis.map { it.toString() } + uis.map { it.toChannelMap().toString() } + listOf(runCatching { fake("/state") }.getOrDefault("")) +
            listOf(if (childLog.isFile) childLog.readText() else "") + core.calls
        for (s in secrets) for (line in printed) assertFalse("secret leaked into: ${line.take(120)}", line.contains(s))
        for (line in printed) assertFalse("refresh token leaked", Regex("FMOCK-refresh-[A-Za-z0-9]").containsMatchIn(line))
    }

    private fun authedDone(c: FoxSignInController, v: FoxVault) {
        assertEquals(c.ui().toString(), FoxSignInUi.DONE, c.ui().state)
        assertTrue(c.account.state is FoxAccountState.Authenticated)
        assertTrue(v.state() is VaultState.Ready)
        val tok = v.read()!!.token; secrets += tok
        assertEquals("vault token = the grant FxA minted last", state()["latest_refresh_fp"], fp(tok))
        val cr = coreStatus().credential!!
        assertTrue("core acked what the vault holds", cr.held && cr.ackedGen == cr.gen && !cr.unacked)
    }

    private fun assertNotAuthed(c: FoxSignInController, v: FoxVault) {
        assertFalse(c.account.state is FoxAccountState.Authenticated)
        assertFalse(v.state() is VaultState.Ready)
        assertNotEquals(FoxSignInUi.DONE, c.ui().state)
    }

    // ================================================================ LOAD --
    @Test fun L1_loadContractAcceptsOnlyThePinnedDevCore() {
        val st = core.status()
        assertNotNull("load: ${core.loadError}", st)
        val l = core.lastLoad!!
        assertEquals("0.0.0-ci.15", l["version"]); assertEquals(2L, l["api"]); assertEquals("dev-api2", l["core_channel"])
        assertTrue(st!!.supportsBrowserSignIn)
        assertTrue(st.capabilities!!.containsAll(listOf("credential_ack", "session_exchange", "session_end", "test_harness")))
        row("L1", "PASS load contract (dev-api2 pin, version 0.0.0-ci.15, caps ${st.capabilities})")
    }

    // ============================================================ EXCHANGE --
    @Test fun X1_successfulExchangeCommitAckEnd() {
        val v = openVault(); val c = controller(v); val t = sessionToken()
        assertEquals(FoxSignInUi.PAGE, c.begin().state)
        assertNull(page(c, t))
        await(c)
        authedDone(c, v)
        assertEquals("m***@fakemozilla.invalid", c.ui().accountHint)
        assertFalse(c.ui().sessionLeftOpen)
        assertEquals(1, grants()); assertEquals(1, destroys())
        val order = records().map { it["path"] }
        assertEquals(listOf("/v1/recovery_email/status", "/v1/oauth/token", "/v1/session/destroy"), order)
        assertEquals(listOf("api.accounts.firefox.com"), records().map { it["original_host"] }.distinct())
        assertEquals(0L, state()["unexpected_requests"])
        val ops = core.calls.filter { it != "status" && it != "load" }
        assertEquals(listOf("exchange", "take", "ack", "end"), ops)
        row("X1", "PASS exchange→TAKE→vault commit→ACK→end; FxA records ${order}; core ops $ops")
    }

    @Test fun X2_invalidSessionFailsWithoutGrant() {
        knob("session_invalid", 1)
        val v = openVault(); val c = controller(v); c.begin(); page(c, sessionToken())
        val u = await(c)
        assertEquals(FoxSignInUi.FAILED, u.state); assertNotAuthed(c, v)
        assertEquals(0, grants())
        row("X2", "PASS invalid session → ${u.state}/${u.reason}, 0 grants, vault ${v.state()::class.simpleName}")
    }

    @Test fun X3_sessionExpiresMidFlow() {
        knob("session_unverified", 1)
        val v = openVault(); val c = controller(v); c.begin(); page(c, sessionToken())
        await(c, 30_000) { it.state == FoxSignInUi.VERIFICATION_PENDING || it.terminal }
        knob("session_invalid", 1)
        val u = await(c)
        assertEquals(FoxSignInUi.FAILED, u.state); assertNotAuthed(c, v); assertEquals(0, grants())
        row("X3", "PASS unverified then expired → ${u.state}/${u.reason}, 0 grants")
    }

    @Test fun X4_malformedFxaReplyIsTransientThenSucceeds() {
        knob("status_malformed", 1)
        val v = openVault(); val c = controller(v); c.begin(); page(c, sessionToken())
        await(c); authedDone(c, v)
        assertEquals(1, grants())
        assertTrue(recs("/v1/recovery_email/status").size >= 2)
        row("X4", "PASS truncated FxA JSON → retried → DONE, 1 grant, status calls ${recs("/v1/recovery_email/status").size}")
    }

    @Test fun X5_timeoutRestartsFoxThenSucceedsWithOneGrant() {
        core.exchangeTimeoutMs = 4_000
        knob("status_delay_once_ms", 9_000) // only the first FxA status call hangs
        val v = openVault(); val c = controller(v); c.status0()
        val pid0 = core.pid()
        c.begin(); page(c, sessionToken())
        // first exchange times out → link kills :fox → controller reconnects (status() respawns)
        await(c, 60_000); authedDone(c, v)
        assertTrue("a new :fox was started", core.spawns >= 2); assertNotEquals(pid0, core.pid())
        assertEquals(1, grants())
        row("X5", "PASS exchange timeout → :fox killed+respawned (pid $pid0→${core.pid()}) → re-exchange → DONE, 1 grant")
    }

    private fun FoxSignInController.status0() { assertNotNull(core.status()) }

    @Test fun X5b_repeatedTimeoutsFailBounded() {
        core.exchangeTimeoutMs = 2_000
        knob("status_delay_ms", 6_000)
        val v = openVault(); val c = controller(v); c.begin(); page(c, sessionToken())
        val u = await(c, 120_000)
        assertNotEquals(FoxSignInUi.DONE, u.state); assertNotAuthed(c, v); assertEquals(0, grants())
        row("X5b", "PASS repeated timeouts → ${u.state}/${u.reason} after ${core.spawns} :fox starts, 0 grants")
    }

    @Test fun X6_lostConnectionToFxaRecovers() {
        knob("status_drop", 1)
        val v = openVault(); val c = controller(v); c.begin(); page(c, sessionToken())
        await(c); authedDone(c, v)
        assertEquals(1, grants())
        row("X6", "PASS FxA connection dropped once → retried → DONE, 1 grant")
    }

    @Test fun X7_lateReplyAfterCancelIsAbandoned() {
        knob("status_delay_ms", 3_000)
        val v = openVault(); val c = controller(v); c.begin(); page(c, sessionToken())
        Thread.sleep(800)
        val cu = c.cancel(c.ui().attempt)
        assertEquals(FoxSignInUi.CANCELLED, cu.state)
        Thread.sleep(8_000) // the late reply lands (status verified → grant in the core)
        assertNotAuthed(c, v)
        val cr = coreStatus().credential
        assertTrue("late token dropped from the core, never stored", cr == null || !cr.held || !cr.unacked)
        row("X7", "PASS cancel during exchange; late reply abandoned: vault ${v.state()::class.simpleName}, grants ${grants()}, destroys ${destroys()}, core credential $cr")
    }

    @Test fun X8_duplicateMessageAndRepeatedExchangeGrantOnce() {
        val v = openVault(); val c = controller(v); c.begin(); val t = sessionToken()
        page(c, t); val dup = page(c, t)
        await(c); authedDone(c, v)
        assertEquals(1, grants())
        // core-level idempotency (rev 2.3 draft): same session twice → already_exchanged, no 2nd grant
        knob("rotate", 0)
        val t2 = sessionToken()
        val r1 = FoxExchangeReply.parse(core.rawExchange("""{"session_token":"$t2","wait_ms":0,"destroy_session":false}"""))
        val r2 = FoxExchangeReply.parse(core.rawExchange("""{"session_token":"$t2","wait_ms":0,"destroy_session":false}"""))
        assertTrue(r1.ok); assertTrue(r2.ok); assertTrue(r2.alreadyExchanged); assertEquals(r1.gen, r2.gen)
        assertEquals(2, grants())
        core.ackCredential(r1.instance!!, r1.gen, true)
        row("X8", "PASS duplicate page message ignored (reply $dup), 1 grant; core: 2nd exchange of one session already_exchanged=${r2.alreadyExchanged}, same gen ${r2.gen}")
    }

    @Test fun X9_concurrentSignInsSupersedeAndCoreGrantsOnce() {
        val v = openVault(); val c = controller(v)
        val a1 = c.begin().attempt
        val a2 = c.begin().attempt
        assertNotEquals(a1, a2)
        val logsBefore = logs.size
        val old = c.onPageMessage(a1, ORIGIN, true, loginMsg(sessionToken()))
        assertNull("no reply to a superseded attempt", old)
        assertTrue("superseded attempt rejected: ${logs.drop(logsBefore)}", logs.drop(logsBefore).any { it.contains("rejected") || it.contains("refused") })
        assertEquals("nothing reached the core for the old attempt", 0, core.calls.count { it == "exchange" })
        page(c, sessionToken())
        await(c); authedDone(c, v); assertEquals(1, grants())
        // core-level: two exchanges of one session at the same instant → one grant
        val t = sessionToken()
        val req = """{"session_token":"$t","wait_ms":0,"destroy_session":false}"""
        val th = Thread { core.rawExchange(req, race = true) }; th.start()
        val r = core.rawExchange(req, race = true); th.join(30_000)
        assertEquals("exactly one more grant for the concurrent pair", 2, grants())
        FoxExchangeReply.parse(r).instance?.let { inst -> core.ackCredential(inst, coreStatus().credential!!.gen, true) }
        row("X9", "PASS 2nd begin supersedes (old attempt rejected, no reply, 0 exchanges); concurrent core exchanges of one session → 1 grant")
    }

    @Test fun X10_cancelDuringGrantDropsTheCoreCopy() {
        knob("grant_delay_ms", 3_000)
        val v = openVault(); val c = controller(v); c.begin(); page(c, sessionToken())
        Thread.sleep(1_000)
        assertEquals(FoxSignInUi.CANCELLED, c.cancel(c.ui().attempt).state)
        Thread.sleep(8_000)
        assertNotAuthed(c, v)
        val cr = coreStatus().credential
        assertTrue("minted token not kept unacked in the core: $cr", cr == null || !cr.held || !cr.unacked)
        row("X10", "PASS cancel during the grant: vault empty, core copy dropped ($cr), grants ${grants()}, destroys ${destroys()}")
    }

    @Test fun X11_otherAccountThanThePageIsRejected() {
        knob("session_email_alt", 1)
        val v = openVault(); val c = controller(v); c.begin(); page(c, sessionToken())
        val u = await(c)
        assertNotEquals(FoxSignInUi.DONE, u.state); assertNotAuthed(c, v)
        val cr = coreStatus().credential
        assertTrue("foreign token not kept: $cr", cr == null || !cr.held || !cr.unacked)
        row("X11", "PASS FxA names another account than the page → ${u.state}/${u.reason}, nothing stored, destroys ${destroys()}")
    }

    // =============================================================== VAULT --
    @Test fun V2_vaultCommitFailureNoAckThenRetryWithoutSecondGrant() {
        val v = openVault(); val c = controller(v); c.begin(); page(c, sessionToken())
        sync.failing = true
        val u = await(c, 60_000) { it.terminal }
        assertTrue("vault failure is retryable, not authenticated: $u", u.retryable && u.reason!!.startsWith("vault_"))
        assertFalse(v.state() is VaultState.Ready)
        val cr = coreStatus().credential!!
        assertTrue("no ACK while the vault failed: $cr", cr.held && cr.unacked)
        sync.failing = false
        assertTrue(c.retryCommit(c.ui().attempt))
        await(c) { it.state == FoxSignInUi.DONE }; authedDone(c, v)
        assertEquals(1, grants())
        row("V2", "PASS vault commit failure (${u.state}, retryable=${u.retryable}) → core keeps unacked token → retry → DONE, 1 grant")
    }

    @Test fun V3_corruptVaultIsRecoveryNotAuthenticated() {
        val v = openVault(); val c = controller(v); c.begin(); page(c, sessionToken()); await(c); authedDone(c, v)
        v.close(); opened.remove(v)
        val rec = vaultDir.listFiles()!!.filter { it.isFile && it.name != FoxVault.LOCK_FILE && it.length() > 0 }
        assertTrue(rec.isNotEmpty())
        for (f in rec) { val b = f.readBytes(); b[b.size / 2] = (b[b.size / 2].toInt() xor 0x5a).toByte(); f.writeBytes(b) }
        val v2 = openVault()
        assertTrue("corrupt vault → ${v2.state()}", v2.state() is VaultState.RecoveryRequired)
        val c2 = controller(v2)
        assertFalse(c2.account.state is FoxAccountState.Authenticated)
        val b = c2.begin()
        assertEquals(FoxSignInUi.REFUSED, b.state)
        row("V3", "PASS corrupted record → ${v2.state()} → not authenticated, new sign-in ${b.state}/${b.reason}")
    }

    @Test fun V4_V5_restartRecoversVaultAndReconcilesWithCore() {
        val v = openVault(); val c = controller(v); c.begin(); page(c, sessionToken()); await(c); authedDone(c, v)
        val tok = v.read()!!.token
        val take = core.takeCredential(); take.refreshToken?.let { secrets += it }
        assertEquals("TAKE = vault token (same gen, acked)", tok, take.refreshToken); assertEquals(true, take.acked)
        // full restart: both processes
        core.kill(); v.close(); opened.remove(v)
        val v2 = openVault()
        assertTrue(v2.state() is VaultState.Ready); assertEquals(tok, v2.read()!!.token)
        val m = FoxAccountMachine().also { it.apply(FoxAccountEvent.RestoredFromVault(v2.state())) }
        assertTrue(m.state is FoxAccountState.Authenticated)
        val st = core.status()!!
        assertTrue("new :fox holds nothing the app did not give it", st.credential?.held != true)
        row("V4/V5", "PASS restart: vault Ready gen ${(v2.state() as VaultState.Ready).generation}, account Authenticated; before restart TAKE==vault (acked); new :fox empty")
    }

    // ============================================================ TAKE/ACK --
    @Test fun T2_T3_ackFailuresAndRepeatedAck() {
        val t = sessionToken()
        assertNotNull(core.status())
        val r = FoxExchangeReply.parse(core.rawExchange("""{"session_token":"$t","wait_ms":0,"destroy_session":false}"""))
        assertTrue(r.ok)
        val take = core.takeCredential(); take.refreshToken?.let { secrets += it }
        assertEquals(r.gen, take.gen)
        val wrongGen = core.ackCredential(r.instance!!, r.gen + 5, false)
        assertFalse(wrongGen.ok)
        val wrongInst = core.ackCredential("0123456789abcdef", r.gen, false)
        assertFalse(wrongInst.ok); assertTrue(wrongInst.instanceMismatch)
        assertTrue(coreStatus().credential!!.unacked)
        val a1 = core.ackCredential(r.instance!!, r.gen, false); val a2 = core.ackCredential(r.instance!!, r.gen, false)
        assertTrue(a1.ok); assertTrue("repeated ACK is idempotent", a2.ok); assertEquals(a1.ackedGen, a2.ackedGen)
        assertFalse(coreStatus().credential!!.unacked)
        row("T2/T3", "PASS ACK wrong gen refused (${wrongGen.errorCode}), wrong instance = instance_mismatch, repeated ACK idempotent (acked_gen ${a2.ackedGen})")
    }

    /// Wraps the pipe core and SIGKILLs :fox right before the named op reaches it.
    private inner class CrashBefore(private val op: String, private val times: Int = 1) : com.chakcaad.aethone.fox.FoxSignInCore by core {
        var hits = 0
        override fun takeCredential(): FoxTakenCredential { if (op == "take" && hits++ < times) core.kill(); return core.takeCredential() }
        override fun ackCredential(instance: String, gen: Long, drop: Boolean): com.chakcaad.aethone.fox.FoxAckReply { if (op == "ack" && !drop && hits++ < times) core.kill(); return core.ackCredential(instance, gen, drop) }
    }

    @Test fun T4_crashBetweenExchangeAndCommitReExchangesTheLiveSession() {
        val v = openVault(); val w = CrashBefore("take"); val c = controller(v, w); c.begin(); page(c, sessionToken())
        await(c); authedDone(c, v)
        assertTrue("the crash was injected", w.hits >= 1)
        assertTrue(core.spawns >= 2)
        assertEquals("the session was kept (two-phase) and ended once, after the commit", 1, destroys())
        row("T4", "PASS :fox killed after exchange before TAKE → new :fox → re-exchange of the still-open session → DONE; grants ${grants()} (the lost one was never stored), destroys ${destroys()}")
    }

    @Test fun T5_crashAfterCommitBeforeAckIsStillDone() {
        val v = openVault(); val w = CrashBefore("ack"); val c = controller(v, w); c.begin(); page(c, sessionToken())
        val u = await(c)
        assertEquals(u.toString(), FoxSignInUi.DONE, u.state)
        assertTrue(v.state() is VaultState.Ready); assertTrue(c.account.state is FoxAccountState.Authenticated)
        assertEquals(1, grants())
        val tok = v.read()!!.token; secrets += tok
        assertEquals(state()["latest_refresh_fp"], fp(tok))
        assertFalse("the FxA session is still ended after re-loading the new :fox", u.sessionLeftOpen)
        assertEquals(1, destroys())
        row("T5", "PASS :fox killed after the durable commit, before ACK → DONE (vault holds the token, 1 grant); sessionLeftOpen=${u.sessionLeftOpen}")
    }

    @Test fun T6_mainProcessRestartAfterExchangeFinishesFromTheSameFox() {
        val v = openVault()
        val blocker = java.util.concurrent.CountDownLatch(1)
        val parking = object : com.chakcaad.aethone.fox.FoxSignInCore by core {
            override fun takeCredential(): FoxTakenCredential { blocker.await(); return FoxTakenCredential.failed("E_IPC: main process gone") }
        }
        val c = controller(v, parking); c.begin(); page(c, sessionToken())
        await(c, 60_000) { it.state == FoxSignInUi.FINISHING || it.terminal }
        // "main process dies": abandon the controller and its vault handle; :fox stays alive
        v.close(); opened.remove(v)
        val v2 = openVault(); val c2 = controller(v2)
        val r = c2.restore()
        val u = await(c2) { it.terminal }
        blocker.countDown()
        assertEquals("restored: ${r.state}", FoxSignInUi.DONE, u.state)
        authedDone(c2, v2)
        assertEquals(1, grants())
        row("T6", "PASS main process restart after EXCHANGED with :fox alive → restore() TAKE(instance,gen)→commit→ACK → DONE, 1 grant, sessionLeftOpen=${u.sessionLeftOpen}")
    }

    @Test fun T6b_restartWithDeadFoxIsInterruptedNoFalseAuth() {
        val v = openVault()
        val blocker = java.util.concurrent.CountDownLatch(1)
        val parking = object : com.chakcaad.aethone.fox.FoxSignInCore by core {
            override fun takeCredential(): FoxTakenCredential { blocker.await(); return FoxTakenCredential.failed("E_IPC: gone") }
        }
        val c = controller(v, parking); c.begin(); page(c, sessionToken())
        await(c, 60_000) { it.state == FoxSignInUi.FINISHING || it.terminal }
        v.close(); opened.remove(v); core.kill()
        val v2 = openVault(); val c2 = controller(v2)
        val u = c2.restore()
        blocker.countDown()
        assertEquals(FoxSignInUi.INTERRUPTED, await(c2).state)
        assertNotAuthed(c2, v2)
        row("T6b", "PASS both processes died after EXCHANGED → ${u.state}, nothing stored, no false authenticated (token died with :fox)")
    }

    @Test fun T6c_restartRefusesAStaleOrForeignGeneration() {
        val v = openVault()
        val blocker = java.util.concurrent.CountDownLatch(1)
        val parking = object : com.chakcaad.aethone.fox.FoxSignInCore by core {
            override fun takeCredential(): FoxTakenCredential { blocker.await(); return FoxTakenCredential.failed("E_IPC: gone") }
        }
        val c = controller(v, parking); c.begin(); page(c, sessionToken())
        await(c, 60_000) { it.state == FoxSignInUi.FINISHING || it.terminal }
        v.close(); opened.remove(v)
        // while the main process is "dead", another session is exchanged in the same :fox → gen moves on
        val other = FoxExchangeReply.parse(core.rawExchange("""{"session_token":"${sessionToken()}","wait_ms":0,"destroy_session":false}"""))
        assertTrue(other.ok)
        val v2 = openVault(); val c2 = controller(v2)
        c2.restore(); blocker.countDown()
        val u = await(c2)
        assertNotEquals("a foreign/newer gen is never committed for this attempt", FoxSignInUi.DONE, u.state)
        assertFalse(v2.state() is VaultState.Ready)
        row("T6c", "PASS restore with the :fox gen moved on (marker gen ≠ core gen) → ${u.state}; the other token is not stored")
    }

    // ============================================================= SESSION --
    private fun guardianSession(token: String, port: Int = 0) = FoxSession.guardian(
        FoxGuardianConfig(FoxCredential.Refresh(token), endpoint = "https://guardian.harness.invalid", server = proxyAddr,
            dns = listOf("https://127.0.0.1:9/dns-query"), startTimeoutMs = 30_000, connectTimeoutMs = 8_000, credentialAck = true), port)

    private fun readN(ins: InputStream, n: Int) = ByteArray(n).also { b -> var o = 0; while (o < n) { val r = ins.read(b, o, n - o); check(r >= 0) { "eof" }; o += r } }

    private fun socks(port: Int, s: FoxSession, atyp: ByteArray): Pair<Int, String> {
        Socket().use { k ->
            k.soTimeout = 15_000; k.connect(InetSocketAddress("127.0.0.1", port), 3000)
            val o = k.getOutputStream(); val i = k.getInputStream()
            o.write(byteArrayOf(5, 1, 2)); assertEquals(2, readN(i, 2)[1].toInt())
            val u = s.username.toByteArray(); val p = s.password.toByteArray()
            o.write(byteArrayOf(1, u.size.toByte()) + u + byteArrayOf(p.size.toByte()) + p); assertEquals(0, readN(i, 2)[1].toInt())
            o.write(byteArrayOf(5, 1, 0) + atyp)
            val rep = readN(i, 10)[1].toInt() and 0xff
            if (rep != 0) return rep to ""
            o.write("GET /m462 HTTP/1.1\r\nHost: harness.example\r\nConnection: close\r\n\r\n".toByteArray())
            return 0 to (try { i.readBytes().toString(Charsets.UTF_8) } catch (_: Exception) { "" })
        }
    }
    private fun ipv4(a: Int, b: Int, c: Int, d: Int, port: Int) = byteArrayOf(1, a.toByte(), b.toByte(), c.toByte(), d.toByte(), (port shr 8).toByte(), port.toByte())

    private fun signedIn(): Pair<FoxVault, String> {
        val v = openVault(); val c = controller(v); c.begin(); page(c, sessionToken()); await(c); authedDone(c, v)
        return v to v.read()!!.token
    }

    @Test fun S1_D_startAfterSignInAndDataPlaneThroughTheNewCore() {
        val (v, tok) = signedIn()
        val s = guardianSession(tok)
        val (ok, js) = core.start(s.configJson())
        assertTrue("start: $js", ok)
        val st = FoxCoreStatus.parse(js)!!
        assertTrue(st.running)
        val port = st.listen!!.substringAfterLast(':').toInt()
        // D1 TCP CONNECT through the core's Guardian tunnel (fake CONNECT proxy answers itself)
        val (rep, body) = socks(port, s, ipv4(203, 0, 113, 7, 80))
        assertEquals(0, rep); assertTrue(body, body.contains("FAKEMOZILLA-OK") && body.contains("authority=203.0.113.7:80"))
        // D3 disallowed destination port (Guardian carries 80/443/8080/8443 only) → REP 0x02, no CONNECT upstream
        val before = (state()["connects"] as? List<*>)?.size ?: 0
        val (rep25, _) = socks(port, s, ipv4(203, 0, 113, 7, 25))
        assertEquals(2, rep25)
        assertEquals(before, (state()["connects"] as? List<*>)?.size ?: 0)
        // D2 UDP ASSOCIATE refused (TCP-only core)
        Socket().use { k ->
            k.soTimeout = 5000; k.connect(InetSocketAddress("127.0.0.1", port), 3000)
            val o = k.getOutputStream(); val i = k.getInputStream()
            o.write(byteArrayOf(5, 1, 2)); readN(i, 2)
            val u = s.username.toByteArray(); val p = s.password.toByteArray()
            o.write(byteArrayOf(1, u.size.toByte()) + u + byteArrayOf(p.size.toByte()) + p); readN(i, 2)
            o.write(byteArrayOf(5, 3, 0, 1, 0, 0, 0, 0, 0, 0)); assertEquals(7, readN(i, 10)[1].toInt())
        }
        // wrong SOCKS password refused
        val bad = FoxSession.guardian(FoxGuardianConfig(FoxCredential.Refresh(tok), endpoint = "https://guardian.harness.invalid", server = proxyAddr), 0)
        val refused = try { socks(port, bad, ipv4(203, 0, 113, 7, 80)); false } catch (_: Throwable) { true }
        assertTrue("other SOCKS credentials refused", refused)
        // D5 status/connect records carry no credential
        val sj = core.rawStatus()!!
        assertFalse(sj.contains(tok)); assertFalse(sj.contains(s.password))
        // D4 after STOP no listener remains
        core.stop()
        val closed = try { Socket().use { it.connect(InetSocketAddress("127.0.0.1", port), 1500) }; false } catch (_: IOException) { true }
        assertTrue("listener gone after stop", closed)
        val hosts = records().map { "${it["original_host"]}${it["path"]}" }.toSet()
        assertTrue(hosts.contains("guardian.harness.invalid/api/v1/fpn/token"))
        assertEquals(0L, state()["unexpected_requests"])
        row("S1/D1-D5", "PASS start with the vault's token → running; TCP via SOCKS→Guardian CONNECT = FAKEMOZILLA-OK; port 25 → REP 2 (no upstream CONNECT); UDP → REP 7; foreign SOCKS creds refused; no token in status; listener closed after STOP; control plane $hosts")
    }

    @Test fun S1b_rotationDuringStartIsPersistedThenAcked() {
        val (v, tok) = signedIn()
        knob("rotate", 1)
        val s = guardianSession(tok)
        val (ok, js) = core.start(s.configJson()); assertTrue("start: $js", ok)
        val st = FoxCoreStatus.parse(js)!!
        val genBefore = (v.state() as VaultState.Ready).generation
        val rot = FoxCredentialRotation(v, core)
        val out = rot.afterStart(st, core.pid())
        val newTok = v.read()!!.token; secrets += newTok
        assertNotEquals("rotated token persisted", tok, newTok)
        assertTrue((v.state() as VaultState.Ready).generation > genBefore)
        assertEquals(state()["latest_refresh_fp"], fp(newTok))
        assertFalse("ACK after commit", coreStatus().credential!!.unacked)
        core.stop()
        row("S1b", "PASS FxA rotated the refresh token at START → FoxCredentialRotation TAKE→vault commit (gen $genBefore→${(v.state() as VaultState.Ready).generation})→ACK; outcome $out")
    }

    /// §6 / W6 EVIDENCE (not a fix): FxA rotates the refresh token while a
    /// session runs; :fox dies before the app's TAKE→commit. With FxA NOT
    /// revoking the old token the vault's token still works; WITH revocation
    /// (fake knob `revoke`, real FxA behaviour unknown = U8) the sign-in is lost.
    @Test fun W6_rotationLostWhenFoxDiesBeforeTake() {
        for (revoke in listOf(0L, 1L)) {
            fake("/reset-records")
            knob("rotate", 0); knob("revoke", 0)
            val v = openVault(); val c = controller(v); c.begin(); page(c, sessionToken()); await(c); authedDone(c, v)
            val tok = v.read()!!.token
            knob("rotate", 1); knob("revoke", revoke)
            val (ok, js) = core.start(guardianSession(tok).configJson()); assertTrue("start: $js", ok)
            val cr = FoxCoreStatus.parse(js)!!.credential!!
            assertTrue("FxA rotated at START; the new token is only in :fox memory: $cr", cr.unacked)
            core.kill() // :fox dies before the next status poll → TAKE never happens
            assertEquals("vault still holds the pre-rotation token", tok, v.read()!!.token)
            knob("rotate", 0)
            assertNotNull(core.status())
            val (ok2, js2) = core.start(guardianSession(tok).configJson())
            if (revoke == 0L) assertTrue("old token still accepted when FxA does not revoke: $js2", ok2)
            else { assertFalse("old token revoked → session cannot start: $js2", ok2); assertEquals("E_AUTH", FoxCoreStatus.parse(js2)?.errorCode) }
            core.stop()
            row("W6/revoke=$revoke", "EVIDENCE rotation at START unacked in :fox → :fox SIGKILL before TAKE → vault keeps the old token → restart ${if (ok2) "works (FxA kept the old token valid)" else "fails E_AUTH (rotation lost → re-sign-in)"}")
            v.close(); opened.remove(v); vaultDir.deleteRecursively(); markerFile.delete()
        }
    }

    @Test fun S2_noSessionWithoutASuccessfulExchange() {
        knob("session_invalid", 1)
        val v = openVault(); val c = controller(v); c.begin(); page(c, sessionToken()); await(c)
        assertNotAuthed(c, v)
        assertNull("no credential to start with", v.read())
        val st = coreStatus()
        assertFalse(st.running); assertNull(st.listen)
        row("S2", "PASS failed exchange → vault has no credential, core idle (no listener); FoxEngineOwner refuses START on an empty vault (E_NOT_SIGNED_IN, existing JVM test)")
    }

    @Test fun S3_S4_stopAndStartWhileAnExchangeIsInFlight_coreLevel() {
        knob("status_delay_ms", 6_000)
        assertNotNull(core.status())
        val t = sessionToken()
        var exReply: String? = null
        val th = Thread { exReply = core.rawExchange("""{"session_token":"$t","wait_ms":0,"destroy_session":false}""", race = true) }
        th.start(); Thread.sleep(700)
        val (startOk, startReply) = core.start(guardianSession("AETHONE-TEST-unissued-${System.nanoTime()}").configJson(), race = true)
        assertFalse("start refused while exchanging: $startReply", startOk)
        val t0 = System.currentTimeMillis()
        core.stop(race = true)
        th.join(10_000)
        val dt = System.currentTimeMillis() - t0
        val r = FoxExchangeReply.parse(exReply)
        assertFalse(r.ok); assertTrue("stop cancels quickly ($dt ms)", dt < 3_000)
        assertEquals(0, grants())
        assertFalse(coreStatus().running)
        row("S3/S4", "PASS (core-level race) START during exchange refused (${startReply?.take(60)}); STOP cancelled the exchange in $dt ms (${r.errorCode}), 0 grants, no session")
    }

    @Test fun S5_foxCrashDuringSessionLeavesNoListenerAndRecovers() {
        val (_, tok) = signedIn()
        val s = guardianSession(tok)
        val (ok, js) = core.start(s.configJson()); assertTrue(ok)
        val port = FoxCoreStatus.parse(js)!!.listen!!.substringAfterLast(':').toInt()
        core.kill()
        val closed = try { Socket().use { it.connect(InetSocketAddress("127.0.0.1", port), 1500) }; false } catch (_: IOException) { true }
        assertTrue("no listener survives :fox death", closed)
        val st = core.status()!!
        assertFalse(st.running)
        val s2 = guardianSession(tok)
        val (ok2, js2) = core.start(s2.configJson()); assertTrue("restart: $js2", ok2)
        val p2 = FoxCoreStatus.parse(js2)!!.listen!!.substringAfterLast(':').toInt()
        assertEquals(0, socks(p2, s2, ipv4(203, 0, 113, 9, 443)).first)
        core.stop()
        row("S5", "PASS :fox SIGKILL during a session → listener gone; new :fox idle; START again from the vault token → data flows")
    }

    @Test fun S6_failedStartLeavesNoListener() {
        assertNotNull(core.status())
        val (ok, js) = core.start(guardianSession("AETHONE-TEST-not-issued-${System.nanoTime()}").configJson())
        assertFalse("start with a token FxA never issued must fail: $js", ok)
        val st = coreStatus()
        assertFalse(st.running); assertNull(st.listen)
        row("S6", "PASS START with an unknown refresh token → refused (${js?.take(80)}), no listener, core stopped")
    }
}
