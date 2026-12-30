package com.chakcaad.aethone.fox

import com.chakcaad.aethone.fox.vault.CountingDirSync
import com.chakcaad.aethone.fox.vault.FakeCredentialCipher
import com.chakcaad.aethone.fox.vault.FoxAccountEvent
import com.chakcaad.aethone.fox.vault.FoxAccountMachine
import com.chakcaad.aethone.fox.vault.FoxAccountState
import com.chakcaad.aethone.fox.vault.FoxVault
import com.chakcaad.aethone.fox.vault.VaultDirSync
import com.chakcaad.aethone.fox.vault.VaultState
import com.chakcaad.aethone.shield.MiniJson
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import java.security.MessageDigest

/// M4.6.1 — end-to-end MOCK matrix of the browser sign-in (spec §5): the real
/// FoxSignInController + FoxBrowserSignIn + FoxWebChannelGate + FoxVault
/// (file-backed, fake cipher) + FoxCredentialRotation + FoxAccountMachine,
/// against [MockCore], a JVM model of the fox-core rev 2.3-draft contract
/// (§9 TAKE/ACK, §10 exchange, §11 end/idempotency) whose FxA side is
/// [MockFxa] — every request it "receives" is recorded (fingerprints only).
/// Nothing here opens a socket; nothing can reach Mozilla.
///
/// Every test ends with [audit]: request set expected/forbidden, no secret in
/// any log line / UI state / record, Vault ⇔ core consistency, and no false
/// "authenticated" after a failure. (Connected-ness is never claimed by the
/// sign-in: DONE means "vault committed", FoxLink.isConnected stays the only
/// "connected" signal; asserted by [FoxSignInUi] having no such state.)
class FoxSignInControllerTest {
    @get:Rule val tmp = TemporaryFolder()

    // ----------------------------------------------------------------- mock FxA

    class MockFxa {
        class Session(val email: String, var unverifiedChecks: Int = 0, var valid: Boolean = true, var ended: Boolean = false)

        val sessions = HashMap<String, Session>()
        val records = mutableListOf<String>()
        var grants = 0
        var forced5xx = false

        fun fp(t: String): String = MessageDigest.getInstance("SHA-256").digest(t.toByteArray()).joinToString("") { "%02x".format(it) }.take(12)

        fun add(token: String, email: String, unverified: Int = 0) { sessions[token] = Session(email, unverified) }

        /// GET /v1/recovery_email/status
        fun status(token: String): Pair<Int, Session?> {
            records += "GET /v1/recovery_email/status ${fp(token)}"
            if (forced5xx) return 503 to null
            val s = sessions[token]
            if (s == null || !s.valid || s.ended) return 401 to null
            return 200 to s
        }

        /// POST /v1/oauth/token grant=fxa-credentials
        fun grant(token: String): String? {
            records += "POST /v1/oauth/token fxa-credentials ${fp(token)}"
            val s = sessions[token] ?: return null
            if (!s.valid || s.ended) return null
            grants++
            return "MOCK-refresh-%04d-".format(grants) + "0123456789abcdef".repeat(2)
        }

        /// POST /v1/session/destroy
        fun destroy(token: String): Boolean {
            records += "POST /v1/session/destroy ${fp(token)}"
            val s = sessions[token] ?: return false
            if (!s.valid || s.ended) return false
            s.ended = true
            return true
        }
    }

    // ----------------------------------------------------------------- mock core

    /// JVM model of one libfoxcore (rev 2.3 draft) per :fox process.
    class MockCore(val fxa: MockFxa) : FoxSignInCore {
        var instance = "00000000000000a1"
        var gen = 0L
        var token: String? = null
        var ackedGen = 0L
        var exchangedFp: String? = null
        var exchangedGen = 0L
        var exchangedEmail: String? = null
        var capabilities = listOf("credential_ack", "session_exchange", "session_end")
        var running = false
        var reachable = true
        val calls = mutableListOf<String>()

        // fault knobs
        var exchangeMode = "normal" // normal | timeout | malformed | disconnect | crash_after_grant
        var exchangeModeOnce = false
        var beforeExchangeReply: (() -> Unit)? = null
        var crashBeforeAck = false
        var ackFails = false
        /// M4.6.2: model the REAL FoxLink after a :fox death — TAKE/ACK are
        /// refused with E_IPC "core not loaded" until status() re-binds and
        /// re-loads (FoxCoreClientSignInCore.status()); the scripted mock used
        /// to answer E_STATE from the new instance at once.
        var linkModel = false
        private var loaded = true
        var crashBeforeTake = false

        fun crash() {
            instance = "%016x".format((instance.toLong(16) + 1))
            gen = 0; token = null; ackedGen = 0; exchangedFp = null; exchangedGen = 0; exchangedEmail = null
            calls += "CRASH"
            if (linkModel) loaded = false
        }

        private fun st(extra: Map<String, Any?> = emptyMap()): String = MiniJson.write(linkedMapOf<String, Any?>(
            "ok" to true, "state" to if (running) "running" else "stopped", "api" to 2L, "mode" to "guardian",
            "instance" to instance, "capabilities" to capabilities, "credential_seq" to gen,
            "credential" to linkedMapOf("held" to (token != null), "gen" to gen, "acked_gen" to ackedGen, "unacked" to (token != null && gen > ackedGen), "rotation_deferred" to false),
        ) + extra)

        override fun status(): FoxCoreStatus? {
            calls += "status"
            if (!reachable) return null
            loaded = true
            return FoxCoreStatus.parse(st())
        }

        private fun exReply(ok: Boolean, code: String? = null, detail: String? = null, verified: Boolean = false, email: String? = null, already: Boolean = false): String =
            MiniJson.write(linkedMapOf<String, Any?>("ok" to ok, "instance" to instance, "gen" to gen, "acked_gen" to ackedGen,
                "unacked" to (token != null && gen > ackedGen), "held" to (token != null), "verified" to verified, "session_destroyed" to false, "checks" to 1L).apply {
                if (email != null) put("account_email", email)
                if (already) put("already_exchanged", true)
                if (!ok) { put("error_code", code); put("detail", detail); put("error", "exchange: [redacted]") }
            })

        override fun exchangeSession(req: FoxExchangeRequest): FoxExchangeReply {
            calls += "exchange"
            val mode = exchangeMode
            if (exchangeModeOnce) exchangeMode = "normal"
            if (!capabilities.contains("session_exchange")) return FoxExchangeReply.failed("E_UNSUPPORTED: no session_exchange")
            when (mode) {
                "timeout" -> return FoxExchangeReply.failed("E_IPC: timeout")
                "malformed" -> return FoxExchangeReply.parse("{\"ok\":true,\"gen\":") // truncated
                "disconnect" -> { crash(); return FoxExchangeReply.failed("E_IPC: binder died") }
            }
            if (running) return FoxExchangeReply.parse(exReply(false, "E_STATE", "busy"))
            val t = req.sessionToken
            val fp = fxa.fp(t)
            if (exchangedFp == fp && token != null && gen >= exchangedGen) return FoxExchangeReply.parse(exReply(true, verified = true, email = exchangedEmail, already = true))
            val (code, s) = fxa.status(t)
            if (code >= 500) return FoxExchangeReply.parse(exReply(false, "E_UPSTREAM", null))
            if (code != 200 || s == null) return FoxExchangeReply.parse(exReply(false, "E_AUTH", "session_invalid"))
            if (s.unverifiedChecks > 0) { s.unverifiedChecks--; return FoxExchangeReply.parse(exReply(false, "E_AUTH", "session_unverified")) }
            val rt = fxa.grant(t) ?: return FoxExchangeReply.parse(exReply(false, "E_AUTH", "session_invalid", verified = true))
            if (rt != token) { gen++; token = rt }
            exchangedFp = fp; exchangedGen = gen; exchangedEmail = s.email
            if (mode == "crash_after_grant") { crash(); return FoxExchangeReply.failed("E_IPC: binder died") }
            beforeExchangeReply?.invoke()
            return FoxExchangeReply.parse(exReply(true, verified = true, email = s.email))
        }

        override fun endSession(req: FoxEndSessionRequest): FoxEndSessionReply {
            calls += "end"
            if (!capabilities.contains("session_end")) return FoxEndSessionReply.failed("E_UNSUPPORTED: no session_end")
            val ok = fxa.destroy(req.sessionToken)
            if (ok && exchangedFp == fxa.fp(req.sessionToken)) exchangedFp = null
            return FoxEndSessionReply.parse(if (ok) """{"ok":true,"instance":"$instance","session_destroyed":true}""" else """{"ok":false,"error_code":"E_AUTH","detail":"session_invalid","instance":"$instance"}""")
        }

        override fun takeCredential(): FoxTakenCredential {
            calls += "take"
            if (crashBeforeTake) { crashBeforeTake = false; crash() }
            if (!loaded) return FoxTakenCredential.failed("E_IPC: core not loaded")
            val t = token ?: return FoxTakenCredential.parse("""{"ok":false,"error":"no credential held","error_code":"E_STATE","instance":"$instance","gen":0,"seq":0,"acked":false}""")
            return FoxTakenCredential.parse(MiniJson.write(linkedMapOf("ok" to true, "instance" to instance, "gen" to gen, "seq" to gen, "acked" to (gen <= ackedGen), "refresh_token" to t)))
        }

        override fun ackCredential(instance: String, gen: Long, drop: Boolean): FoxAckReply {
            calls += if (drop) "ack-drop" else "ack"
            if (crashBeforeAck) { crashBeforeAck = false; crash() }
            if (!loaded) return FoxAckReply.failed("E_IPC: core not loaded")
            if (ackFails) return FoxAckReply.failed("E_IPC: ack lost")
            if (instance != this.instance) return FoxAckReply.parse("""{"ok":false,"error_code":"E_STATE","detail":"instance_mismatch","instance":"${this.instance}","gen":${this.gen},"acked_gen":$ackedGen,"unacked":false,"held":${token != null}}""")
            if (gen < 1 || gen > this.gen) return FoxAckReply.parse("""{"ok":false,"error_code":"E_STATE","detail":"gen_unknown","instance":"$instance","gen":${this.gen},"acked_gen":$ackedGen,"unacked":true,"held":true}""")
            if (drop) {
                if (gen != this.gen) return FoxAckReply.parse("""{"ok":false,"error_code":"E_STATE","detail":"gen_not_newest","instance":"$instance","gen":${this.gen},"acked_gen":$ackedGen,"unacked":true,"held":true}""")
                token = null; ackedGen = gen; exchangedFp = null
            } else if (gen > ackedGen) ackedGen = gen
            return FoxAckReply.parse("""{"ok":true,"instance":"$instance","gen":${this.gen},"acked_gen":$ackedGen,"unacked":${token != null && this.gen > ackedGen},"held":${token != null}}""")
        }
    }

    // ----------------------------------------------------------------- harness

    /// Virtual-time scheduler (deterministic; no threads).
    inner class VScheduler : FoxSignInScheduler {
        private val q = mutableListOf<Pair<Long, () -> Unit>>()
        override fun schedule(delayMs: Long, task: () -> Unit) { q += (now + delayMs) to task }

        /// Runs everything due within [horizonMs] of virtual time (the
        /// 15 s deadline ticks would otherwise run forever).
        fun drain(horizonMs: Long = 120_000) = advance(horizonMs)

        /// Runs exactly the next task (a process can die between two jobs).
        fun step() {
            val next = q.minByOrNull { it.first } ?: return
            q.remove(next)
            if (next.first > now) now = next.first
            next.second()
        }

        /// Runs only what is due within [ms] of now.
        fun advance(ms: Long) {
            val until = now + ms
            while (true) {
                val next = q.filter { it.first <= until }.minByOrNull { it.first } ?: break
                q.remove(next)
                if (next.first > now) now = next.first
                next.second()
            }
            now = until
        }
    }

    class FailingSync(var failing: Boolean = false) : VaultDirSync {
        private val real = CountingDirSync()
        override fun sync(dir: File) { if (failing) throw IOException("disk full (simulated)"); real.sync(dir) }
    }

    var now = 1_000_000L
    private val fxa = MockFxa()
    private val core = MockCore(fxa)
    private val logs = mutableListOf<String>()
    private val uis = mutableListOf<FoxSignInUi>()
    private val sync = FailingSync()
    private val opened = mutableListOf<FoxVault>()
    private val vaultDir by lazy { File(tmp.root, "vault") }
    private val markerFile by lazy { File(tmp.root, "signin.marker") }
    private var policy: String? = null
    private var foxRunning = false
    private val sched = VScheduler()
    private val secrets = mutableListOf<String>()

    private fun openVault() = FoxVault.open(vaultDir, FakeCredentialCipher(), sync).also { opened += it }

    @After fun tearDown() = opened.forEach { runCatching { it.close() } }

    private fun controller(vault: FoxVault = openVault(), machine: FoxAccountMachine = FoxAccountMachine().also { it.apply(FoxAccountEvent.RestoredFromVault(vault.state())) }) =
        FoxSignInController(core, vault, machine, FoxSignInMarker(markerFile), sched, { policy }, { foxRunning }, { now }, { logs += it }).also { c -> c.addListener { uis += it } }

    private fun sessionToken(n: Int) = "%064x".format(n).also { secrets += it }

    private fun loginMsg(token: String, email: String?, verified: Boolean = true, extra: String = ""): String {
        val e = if (email == null) "" else ""","email":"$email""""
        return """{"id":"account_updates","message":{"command":"fxaccounts:login","messageId":7,"data":{"sessionToken":"$token","uid":"0123456789abcdef0123456789abcdef"$e,"verified":$verified$extra}}}"""
    }

    private val ORIGIN = "https://accounts.firefox.com"

    private fun page(c: FoxSignInController, token: String, email: String? = "user@example.com", verified: Boolean = true, origin: String = ORIGIN, main: Boolean = true) =
        c.onPageMessage(c.ui().attempt, origin, main, loginMsg(token, email, verified))

    /// The spec §5 audit, run at the end of every scenario.
    private fun audit(c: FoxSignInController, vault: FoxVault, expectAuthenticated: Boolean) {
        // 1. no secret anywhere the app could print
        core.token?.let { secrets += it }
        val printed = logs + uis.map { it.toString() } + uis.map { it.toChannelMap().toString() } + fxa.records + core.calls +
            listOf(c.ui().toString(), c.account.toString(), vault.toString(), c.browser.current().toString())
        for (s in secrets) for (line in printed) assertFalse("secret leaked into: $line", line.contains(s))
        for (line in printed) assertFalse("refresh token leaked into: $line", line.contains("MOCK-refresh-"))
        // 2. no false authenticated; DONE ⇔ vault Ready ⇔ account Authenticated
        val authed = c.account.state is FoxAccountState.Authenticated
        assertEquals("account authenticated", expectAuthenticated, authed)
        if (authed) assertTrue("authenticated needs a committed vault", vault.state() is VaultState.Ready)
        if (c.ui().state == FoxSignInUi.DONE) assertTrue(vault.state() is VaultState.Ready)
        if (!expectAuthenticated) assertFalse("a failed sign-in must not say done", c.ui().state == FoxSignInUi.DONE && c.ui().reason == null)
        // 3. Vault ⇔ core: what the vault holds is what the core acked (or the core is gone)
        // ACK only after durable: an acked newest token the core holds must be the vault's
        val stored = vault.read()
        if (core.token != null && core.ackedGen >= core.gen && core.gen > 0) assertEquals("core acked a token the vault lacks", core.token, stored?.token)
        // 4. the UI model has no "connected" state at all
        assertFalse(FoxSignInUi.TERMINAL.any { it.contains("connect") })
        assertTrue(fxa.records.all { it.startsWith("GET /v1/recovery_email/status") || it.startsWith("POST /v1/oauth/token") || it.startsWith("POST /v1/session/destroy") })
    }

    private fun count(prefix: String) = fxa.records.count { it.startsWith(prefix) }
    private val STATUS = "GET /v1/recovery_email/status"
    private val GRANT = "POST /v1/oauth/token"
    private val DESTROY = "POST /v1/session/destroy"

    // =================================================================== §5 sign-in & storage

    @Test fun successfulSignInCommitsThenAcksThenEndsSession() {
        val v = openVault()
        val c = controller(v)
        val t = sessionToken(1); fxa.add(t, "user@example.com")
        assertEquals(FoxSignInUi.PAGE, c.begin().state)
        assertNull(page(c, t))
        sched.drain()
        assertEquals(FoxSignInUi.DONE, c.ui().state)
        assertEquals("u***@example.com", c.ui().accountHint)
        assertFalse(c.ui().sessionLeftOpen)
        // order: exchange → take → (vault) → ack → end
        assertEquals(listOf("status", "exchange", "take", "ack", "end"), core.calls)
        assertEquals(listOf(STATUS, GRANT, DESTROY), fxa.records.map { it.substringBeforeLast(' ').substringBefore(" fxa-") })
        assertTrue(v.state() is VaultState.Ready)
        assertEquals(core.token, v.read()!!.token)
        assertEquals(core.gen, core.ackedGen)
        assertTrue(fxa.sessions[t]!!.ended)
        assertFalse(markerFile.exists())
        audit(c, v, expectAuthenticated = true)
    }

    @Test fun pinnedReleaseCoreWithoutCapabilitiesRefusesBeforeAnyRequest() {
        core.capabilities = listOf("credential_ack") // v0.2.0-guardian.1 (rev 2.1)
        val v = openVault(); val c = controller(v)
        val ui = c.begin()
        assertEquals(FoxSignInUi.REFUSED, ui.state)
        assertEquals(FoxFailurePolicy.E_UNSUPPORTED, ui.reason)
        assertEquals(listOf("status"), core.calls)
        assertTrue(fxa.records.isEmpty())
        audit(c, v, false)
    }

    @Test fun policyRefusalsReleaseFlagOffUiAbsentFoxRunningSignedIn() {
        val v = openVault()
        for (p in listOf(FoxSignInPolicy.RELEASE_BUILD, FoxSignInPolicy.FOX_DISABLED, FoxSignInPolicy.UI_ABSENT)) {
            policy = p
            val c = controller(v)
            assertEquals(p, c.begin().reason)
        }
        policy = null
        foxRunning = true
        assertEquals("fox_running", controller(v).begin().reason)
        foxRunning = false
        core.reachable = false
        assertEquals("core_unavailable", controller(v).begin().reason)
        assertTrue(fxa.records.isEmpty())
        assertTrue(core.calls.none { it == "exchange" })
    }

    // =================================================================== §5 errors & recovery

    @Test fun invalidCredentialFailsWithoutGrantOrStore() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(2); fxa.add(t, "user@example.com"); fxa.sessions[t]!!.valid = false
        c.begin(); page(c, t); sched.drain()
        assertEquals(FoxSignInUi.FAILED, c.ui().state)
        assertEquals("session_invalid", c.ui().reason)
        assertEquals(0, count(GRANT)); assertEquals(0, count(DESTROY))
        assertTrue(v.state() is VaultState.Empty)
        audit(c, v, false)
    }

    @Test fun expiredSessionMidFlowIsInvalid() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(3); fxa.add(t, "user@example.com", unverified = 1)
        c.begin(); page(c, t, verified = false)
        sched.advance(1) // first check: unverified
        assertEquals(FoxSignInUi.VERIFICATION_PENDING, c.ui().state)
        fxa.sessions[t]!!.valid = false // session expired at FxA before the code was entered
        sched.drain()
        assertEquals("session_invalid", c.ui().reason)
        assertEquals(0, count(GRANT))
        audit(c, v, false)
    }

    @Test fun unverifiedSessionIsPolledUntilConfirmed() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(4); fxa.add(t, "user@example.com", unverified = 3)
        c.begin(); page(c, t, verified = false)
        sched.drain()
        assertEquals(FoxSignInUi.DONE, c.ui().state)
        assertEquals(4, count(STATUS)); assertEquals(1, count(GRANT))
        audit(c, v, true)
    }

    @Test fun malformedReplyIsTransientThenSucceeds() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(5); fxa.add(t, "user@example.com")
        core.exchangeMode = "malformed"; core.exchangeModeOnce = true
        c.begin(); page(c, t); sched.drain()
        assertEquals(FoxSignInUi.DONE, c.ui().state)
        audit(c, v, true)
    }

    @Test fun repeatedTimeoutsFailAfterBoundAndEndTheSession() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(6); fxa.add(t, "user@example.com")
        core.exchangeMode = "timeout"
        c.begin(); page(c, t); sched.drain()
        assertEquals(FoxSignInUi.FAILED, c.ui().state)
        assertEquals("exchange_E_IPC", c.ui().reason)
        assertEquals(FoxSignInController.MAX_TRANSIENT + 1, core.calls.count { it == "exchange" })
        assertEquals(0, count(GRANT))
        assertEquals("the live session is ended, not left open", 1, count(DESTROY))
        audit(c, v, false)
    }

    @Test fun mockDisconnectMidExchangeRecovers() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(7); fxa.add(t, "user@example.com")
        core.exchangeMode = "disconnect"; core.exchangeModeOnce = true
        c.begin(); page(c, t); sched.drain()
        assertEquals(FoxSignInUi.DONE, c.ui().state)
        audit(c, v, true)
    }

    @Test fun upstream5xxIsRetriedThenFails() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(8); fxa.add(t, "user@example.com"); fxa.forced5xx = true
        c.begin(); page(c, t); sched.drain()
        assertEquals("exchange_E_UPSTREAM", c.ui().reason)
        assertEquals(0, count(GRANT))
        audit(c, v, false)
    }

    @Test fun userCancelBeforeCaptureSendsNothing() {
        val v = openVault(); val c = controller(v)
        c.begin()
        assertEquals(FoxSignInUi.CANCELLED, c.cancel(c.ui().attempt).state)
        sched.drain()
        assertTrue(fxa.records.isEmpty())
        assertTrue(core.calls.none { it == "exchange" })
        assertTrue(c.account.state is FoxAccountState.Unauthenticated)
        audit(c, v, false)
    }

    @Test fun lateExchangeReplyAfterCancelIsAbandonedNotStored() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(9); fxa.add(t, "user@example.com")
        c.begin(); page(c, t)
        val id = c.ui().attempt
        core.beforeExchangeReply = { c.cancel(id) } // the person closes the page while the grant is in flight
        sched.drain()
        assertEquals(FoxSignInUi.CANCELLED, c.ui().state)
        assertEquals(1, count(GRANT))
        assertTrue("core copy dropped", core.calls.contains("ack-drop"))
        assertNull(core.token)
        assertEquals(1, count(DESTROY))
        assertTrue(v.state() is VaultState.Empty)
        assertFalse(core.calls.contains("take"))
        audit(c, v, false)
    }

    @Test fun duplicateCallbackIsIgnoredAndExchangesOnce() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(10); fxa.add(t, "user@example.com")
        c.begin(); page(c, t); page(c, t); page(c, t)
        sched.drain()
        assertEquals(1, core.calls.count { it == "exchange" })
        assertEquals(1, count(GRANT))
        // and after DONE a replayed callback is refused (attempt ended)
        page(c, t); sched.drain()
        assertEquals(1, count(GRANT))
        audit(c, v, true)
    }

    @Test fun concurrentBeginSupersedesAndOldAttemptCannotFinish() {
        val v = openVault(); val c = controller(v)
        val t1 = sessionToken(11); fxa.add(t1, "user@example.com")
        val t2 = sessionToken(12); fxa.add(t2, "user@example.com")
        c.begin(); val first = c.ui().attempt
        c.onPageMessage(first, ORIGIN, true, loginMsg(t1, "user@example.com"))
        core.beforeExchangeReply = { core.beforeExchangeReply = null; c.begin() } // a second "Sign in" tap while exchanging
        sched.drain()
        val second = c.ui().attempt
        assertTrue(second > first)
        assertTrue("first attempt's token abandoned", core.calls.contains("ack-drop"))
        assertTrue(v.state() is VaultState.Empty)
        // the stale page of attempt 1 cannot inject anything
        assertNull(c.onPageMessage(first, ORIGIN, true, loginMsg(t2, "user@example.com")))
        c.onPageMessage(second, ORIGIN, true, loginMsg(t2, "user@example.com"))
        sched.drain()
        assertEquals(FoxSignInUi.DONE, c.ui().state)
        assertEquals(core.token, v.read()!!.token)
        audit(c, v, true)
    }

    @Test fun retryWithDifferentAccountReplacesSessionWithoutContamination() {
        val v = openVault(); val c = controller(v)
        val a = sessionToken(13); fxa.add(a, "alice@example.com")
        val b = sessionToken(14); fxa.add(b, "bob@example.com")
        c.begin()
        page(c, a, email = "alice@example.com")
        // Alice's exchange is in flight when the page signs in as Bob
        core.beforeExchangeReply = { core.beforeExchangeReply = null; page(c, b, email = "bob@example.com") }
        sched.drain()
        assertEquals(FoxSignInUi.DONE, c.ui().state)
        assertEquals("b***@example.com", c.ui().accountHint)
        assertTrue(fxa.sessions[a]!!.ended); assertTrue(fxa.sessions[b]!!.ended)
        assertEquals(2, count(GRANT))
        assertEquals(core.token, v.read()!!.token) // Bob's token (the newest), Alice's dropped
        audit(c, v, true)
    }

    @Test fun pageEmailThatFxaContradictsIsRejected() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(15); fxa.add(t, "real@example.com")
        c.begin(); page(c, t, email = "claimed@example.com"); sched.drain()
        assertEquals("account_mismatch", c.ui().reason)
        assertNull(core.token); assertTrue(v.state() is VaultState.Empty)
        assertTrue(fxa.sessions[t]!!.ended)
        audit(c, v, false)
    }

    @Test fun reauthForExpectedAccountRejectsAnotherAccount() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(16); fxa.add(t, "other@example.com")
        c.begin(expected = "owner@example.com")
        // the page without any email is refused by the gate already (no exchange)
        c.onPageMessage(c.ui().attempt, ORIGIN, true, loginMsg(t, null)); sched.advance(1)
        assertTrue(core.calls.none { it == "exchange" })
        // the page CLAIMS the expected account; FxA's own answer names another one
        page(c, t, email = "owner@example.com"); sched.drain()
        assertEquals("account_mismatch", c.ui().reason)
        assertTrue(v.state() is VaultState.Empty)
        audit(c, v, false)
    }

    @Test fun vaultFailureOnCommitDoesNotAckAndIsNotAuthenticated() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(17); fxa.add(t, "user@example.com")
        sync.failing = true
        c.begin(); page(c, t); sched.drain()
        assertEquals(FoxSignInUi.FAILED, c.ui().state)
        assertTrue(c.ui().reason!!.startsWith("vault_"))
        assertTrue(c.ui().retryable)
        assertFalse("never ACK what is not durable", core.calls.contains("ack"))
        assertTrue(core.token != null && core.gen > core.ackedGen) // the core still holds it, unacked
        assertFalse("session kept for the retry", fxa.sessions[t]!!.ended)
        assertFalse(c.account.state is FoxAccountState.Authenticated)
        // the disk recovers; the person taps retry: no new page visit, no new grant
        sync.failing = false
        assertTrue(c.retryCommit(c.ui().attempt))
        sched.drain()
        assertEquals(FoxSignInUi.DONE, c.ui().state)
        assertEquals(1, count(GRANT))
        audit(c, v, true)
    }

    @Test fun vaultFailureThenGiveUpDropsCoreCopyAndEndsSession() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(18); fxa.add(t, "user@example.com")
        sync.failing = true
        c.begin(); page(c, t); sched.drain()
        c.cancel(c.ui().attempt); sched.drain()
        assertEquals(FoxSignInUi.CANCELLED, c.ui().state)
        assertTrue(core.calls.contains("ack-drop")); assertNull(core.token)
        assertTrue(fxa.sessions[t]!!.ended)
        audit(c, v, false)
    }

    // =================================================================== crash windows (TAKE/ACK)

    @Test fun foxCrashAfterGrantBeforeTakeReExchangesTheLiveSession() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(19); fxa.add(t, "user@example.com")
        core.exchangeMode = "crash_after_grant"; core.exchangeModeOnce = true
        c.begin(); page(c, t); sched.drain()
        assertEquals(FoxSignInUi.DONE, c.ui().state)
        assertEquals("two grants, one sign-in (rev 2.3 two-phase)", 2, count(GRANT))
        audit(c, v, true)
    }

    /// M4.6.2 regression (found by the host mock E2E, row T4): :fox dies after
    /// the exchange REPLY, before TAKE, and the link answers like the real one
    /// (E_IPC "core not loaded"). Before the fix: 3 commit retries → FAILED
    /// commit_E_IPC although the FxA session was still open.
    @Test fun foxCrashAfterExchangeReplyBeforeTakeOverTheRealLinkReExchanges() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(29); fxa.add(t, "user@example.com")
        core.linkModel = true; core.crashBeforeTake = true
        c.begin(); page(c, t); sched.drain()
        assertEquals(c.ui().toString(), FoxSignInUi.DONE, c.ui().state)
        assertEquals("the lost grant + the re-exchange", 2, count(GRANT))
        assertEquals("the session ended once, after the commit", 1, count(DESTROY))
        assertTrue(core.calls.indexOf("CRASH") < core.calls.lastIndexOf("exchange"))
        audit(c, v, true)
    }

    /// Same window, but the new :fox cannot be reached: bounded, honest failure.
    @Test fun foxCrashBeforeTakeWithUnreachableCoreFailsBounded() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(30); fxa.add(t, "user@example.com")
        core.linkModel = true; core.crashBeforeTake = true
        core.beforeExchangeReply = { core.reachable = false }
        c.begin(); page(c, t); sched.drain()
        assertEquals(FoxSignInUi.FAILED, c.ui().state)
        assertFalse(v.state() is VaultState.Ready)
        audit(c, v, false)
    }

    @Test fun foxCrashBetweenTakeAndAckKeepsTheDurableToken() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(20); fxa.add(t, "user@example.com")
        core.crashBeforeAck = true
        c.begin(); page(c, t); sched.drain()
        // the vault committed before the ACK: the token is durable; the ACK hit a new instance
        assertEquals(FoxSignInUi.DONE, c.ui().state)
        assertTrue(v.state() is VaultState.Ready)
        assertEquals(1, count(GRANT))
        audit(c, v, true)
    }

    @Test fun ackLostButCommittedIsStillDone() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(21); fxa.add(t, "user@example.com")
        core.ackFails = true
        c.begin(); page(c, t); sched.drain()
        assertEquals(FoxSignInUi.DONE, c.ui().state)
        core.ackFails = false
        // the core still shows it unacked: the engine's normal §9 reconciliation re-ACKs (Confirmed, no new generation)
        audit(c, v, true)
    }

    @Test fun restartBeforeExchangeIsInterruptedAndTouchesNothing() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(22); fxa.add(t, "user@example.com", unverified = 100)
        c.begin(); page(c, t, verified = false); sched.advance(1)
        // main process dies here; a new one starts
        val c2 = controller(v)
        val r = c2.restore()
        assertEquals(FoxSignInUi.INTERRUPTED, r.state)
        assertEquals(0, count(GRANT))
        assertFalse(markerFile.exists())
        audit(c2, v, false)
    }

    @Test fun restartAfterExchangeBeforeCommitFinishesFromTheSameFoxInstance() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(23); fxa.add(t, "user@example.com")
        c.begin(); page(c, t)
        // run only the exchange job, then "kill" the main process before the commit job
        val calls0 = core.calls.size
        sched.step() // the exchange job only; the commit job is queued
        assertTrue(core.calls.drop(calls0).contains("exchange"))
        assertFalse(core.calls.contains("take"))
        val m = FoxSignInMarker(markerFile).read()!!
        assertEquals(FoxSignInMarker.PHASE_EXCHANGED, m.phase)
        val c2 = controller(v, FoxAccountMachine())
        val r = c2.restore()
        assertEquals(FoxSignInUi.DONE, r.state)
        assertTrue(r.sessionLeftOpen) // the token died with the process: the session cannot be ended
        assertTrue(v.state() is VaultState.Ready)
        assertEquals(core.gen, core.ackedGen)
        audit(c2, v, true)
    }

    @Test fun restartAfterExchangeWithDeadFoxIsInterruptedNoFalseAuth() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(24); fxa.add(t, "user@example.com")
        c.begin(); page(c, t); sched.step() // the exchange job only
        assertEquals(FoxSignInMarker.PHASE_EXCHANGED, FoxSignInMarker(markerFile).read()!!.phase)
        core.crash()
        val c2 = controller(v, FoxAccountMachine())
        assertEquals(FoxSignInUi.INTERRUPTED, c2.restore().state)
        assertTrue(v.state() is VaultState.Empty)
        audit(c2, v, false)
    }

    @Test fun corruptMarkerIsInterrupted() {
        markerFile.writeText("{not json")
        val v = openVault()
        assertEquals(FoxSignInUi.INTERRUPTED, controller(v).restore().state)
        assertFalse(markerFile.exists())
    }

    // =================================================================== core & lifecycle

    @Test fun foxRunningAtExchangeTimeIsBusyAndFails() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(25); fxa.add(t, "user@example.com")
        c.begin(); page(c, t)
        core.running = true // a Fox session was started meanwhile (outside this owner)
        sched.drain()
        assertEquals("fox_running", c.ui().reason)
        assertEquals(0, count(GRANT))
        audit(c, v, false)
    }

    @Test fun startDuringSignInIsRefusedByBusyGuard() {
        val v = openVault(); val c = controller(v)
        c.begin()
        assertTrue("FoxEngineOwner.start refuses while busy", c.busy())
        c.cancel(c.ui().attempt)
        assertFalse(c.busy())
    }

    @Test fun deadlineTimesOutAndLateResultIsAbandoned() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(26); fxa.add(t, "user@example.com", unverified = 1_000_000)
        c.begin(); page(c, t, verified = false)
        sched.advance(FoxBrowserSignIn.DEADLINE_MS + FoxSignInController.TICK_MS)
        assertEquals(FoxSignInUi.TIMED_OUT, c.ui().state)
        val grants = count(GRANT)
        sched.drain()
        assertEquals(grants, count(GRANT))
        assertTrue(v.state() is VaultState.Empty)
        audit(c, v, false)
    }

    @Test fun alreadyAuthenticatedRefusesNewSignIn() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(27); fxa.add(t, "user@example.com")
        c.begin(); page(c, t); sched.drain()
        assertEquals(FoxSignInUi.DONE, c.ui().state)
        assertEquals("signed_in", c.begin().reason)
        audit(c, v, true)
    }

    // =================================================================== WebView/WebChannel security (through the controller)

    @Test fun untrustedSendersNeverReachTheCore() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(28); fxa.add(t, "user@example.com")
        c.begin(); val id = c.ui().attempt
        val msg = loginMsg(t, "user@example.com")
        assertNull("other origin", c.onPageMessage(id, "https://evil.example", true, msg))
        assertNull("look-alike origin", c.onPageMessage(id, "https://accounts.firefox.com.evil.example", true, msg))
        assertNull("http", c.onPageMessage(id, "http://accounts.firefox.com", true, msg))
        assertNull("iframe of the right origin", c.onPageMessage(id, ORIGIN, false, msg))
        assertNull("null origin", c.onPageMessage(id, null, true, msg))
        assertNull("opaque", c.onPageMessage(id, "null", true, msg))
        // spoofed origin INSIDE the payload from an untrusted frame: still refused (only the framework's origin counts)
        val spoof = """{"origin":"https://accounts.firefox.com","isMainFrame":true,"id":"account_updates","message":{"command":"fxaccounts:login","data":{"sessionToken":"$t","verified":true}}}"""
        assertNull(c.onPageMessage(id, "https://evil.example", true, spoof))
        assertNull("oauth_login refused", c.onPageMessage(id, ORIGIN, true, """{"id":"account_updates","message":{"command":"fxaccounts:oauth_login","data":{"code":"x","state":"y"}}}"""))
        assertNull("wrong channel", c.onPageMessage(id, ORIGIN, true, """{"id":"other","message":{"command":"fxaccounts:login","data":{"sessionToken":"$t"}}}"""))
        sched.drain()
        assertTrue(fxa.records.isEmpty())
        assertTrue(core.calls.none { it == "exchange" })
        assertEquals(FoxSignInUi.PAGE, c.ui().state)
        audit(c, v, false)
    }

    @Test fun callbackAfterPageClosedIsRefused() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(29); fxa.add(t, "user@example.com")
        c.begin(); val id = c.ui().attempt
        c.cancel(id)
        assertNull(c.onPageMessage(id, ORIGIN, true, loginMsg(t, "user@example.com")))
        sched.drain()
        assertTrue(fxa.records.isEmpty())
        audit(c, v, false)
    }

    @Test fun statusAndCanLinkRepliesCarryNoSecretAndKeyMaterialIsDropped() {
        val v = openVault(); val c = controller(v)
        val t = sessionToken(30); fxa.add(t, "user@example.com")
        c.begin(); val id = c.ui().attempt
        val r1 = c.onPageMessage(id, ORIGIN, true, """{"id":"account_updates","message":{"command":"fxaccounts:fxa_status","messageId":"1","data":{}}}""")!!
        assertTrue(r1.contains("\"signedInUser\":null"))
        val r2 = c.onPageMessage(id, ORIGIN, true, """{"id":"account_updates","message":{"command":"fxaccounts:can_link_account","messageId":"2","data":{"email":"user@example.com"}}}""")!!
        assertTrue(r2.contains("\"ok\":true"))
        val kfMarker = "f".repeat(64).also { secrets += it }
        c.onPageMessage(id, ORIGIN, true, loginMsg(t, "user@example.com", extra = ""","keyFetchToken":"$kfMarker","unwrapBKey":"$kfMarker""""))
        sched.drain()
        assertTrue(logs.any { it.contains("sync key material dropped") })
        audit(c, v, true)
    }
}
