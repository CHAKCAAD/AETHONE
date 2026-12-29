package com.chakcaad.aethone.fox

import com.chakcaad.aethone.fox.vault.CipherFailure
import com.chakcaad.aethone.fox.vault.CountingDirSync
import com.chakcaad.aethone.fox.vault.FakeCredentialCipher
import com.chakcaad.aethone.fox.vault.FoxCredentialRotation.Ack
import com.chakcaad.aethone.fox.vault.FoxCredentialRotation.Outcome
import com.chakcaad.aethone.fox.vault.FoxVault
import com.chakcaad.aethone.fox.vault.SimulatedCrash
import com.chakcaad.aethone.fox.vault.StoredCredential
import com.chakcaad.aethone.fox.vault.Tokens
import com.chakcaad.aethone.fox.vault.VaultFaults
import com.chakcaad.aethone.fox.vault.VaultState
import com.chakcaad.aethone.shield.MiniJson
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/// M4.3 Workstream A — [FoxGuardianEngine] (the real lifecycle wiring of
/// FoxCredentialRotation) against a fake core implementing CORE-API-2 rev
/// 2.1 §9 (TAKE/ACK, instance+gen, STOP keeps unacked tokens, rotation
/// deferral with guardian.credential_ack, renew after ACK) and the 2.0
/// behaviour (no capability). Vault = the real FoxVault on a temp dir with
/// the JCE stand-in cipher (keystore failures injectable) and crash points.
/// MOCK evidence only: no libfoxcore, no Android, no network.
class FoxGuardianEngineTest {
    @get:Rule val tmp = TemporaryFolder()

    private val dir by lazy { File(tmp.root, "vault") }
    private val cipher = FakeCredentialCipher()
    private val opened = mutableListOf<FoxVault>()
    private val logs = mutableListOf<String>()

    @After fun tearDown() = opened.forEach { runCatching { it.close() } }

    private fun open(faults: VaultFaults? = null, at: File = dir) = FoxVault.open(at, cipher, CountingDirSync(), faults = faults).also { opened += it }

    /// App process death: drop the vault object (its directory lock) without a clean shutdown.
    private fun die(v: FoxVault) { runCatching { v.close() }; opened -= v }

    class AppDeath : RuntimeException("simulated main-process death")

    // ------------------------------------------------------------------ fake core

    /// One libfoxcore process as seen through :fox (CORE-API-2 §2–§9).
    class FakeCore(var instance: String = "00000000000000a1", var capability: Boolean = true) : FoxEngineCore {
        var loaded = false
        var running = false
        var api = 2
        var token: String? = null
        var gen = 0L
        var ackedGen = 0L
        var deferral = false
        var deferred = false
        /// FxA output waiting for a refresh that was deferred (§9.7).
        var pendingNext: String? = null
        var lastError: Pair<String, String>? = null

        val configs = mutableListOf<Map<*, *>>()
        val acks = mutableListOf<Triple<String, Long, Boolean>>()
        var takes = 0
        var renews = 0
        var stops = 0
        var statusCalls = 0

        // scripted behaviour
        var failLoad: String? = null
        var startError: String? = null
        /// FxA output produced during START (session exchange / rotation), held even when START fails (§9.3).
        var fxaDuringStart: String? = null
        var failTakeOnce: String? = null
        var failNextAck: String? = null
        var onAck: (() -> Unit)? = null
        /// Runs after TAKE took its snapshot (e.g. an FxA rotation racing the app).
        var afterTakeSnapshot: (() -> Unit)? = null
        var garbageStatus: String? = null
        var statusThrowsLikeJni = false

        val held get() = token != null
        val unacked get() = held && gen > ackedGen

        fun die(newInstance: String) {
            instance = newInstance; loaded = false; running = false; token = null; gen = 0; ackedGen = 0
            deferral = false; deferred = false; pendingNext = null; lastError = null
        }

        /// The engine's renewal loop needs an FxA refresh that would rotate to [next].
        fun fxaRefreshDue(next: String) {
            check(running)
            if (capability && deferral && unacked) {
                deferred = true; pendingNext = next; lastError = "E_STATE" to "credential_unacked"
            } else {
                rotate(next)
            }
        }

        private fun rotate(next: String) {
            if (next != token) { gen++; token = next }
        }

        fun statusJson(ok: Boolean = true, errorCode: String? = null, state: String = if (running) "running" else "stopped"): String {
            val sb = StringBuilder("""{"ok":$ok,"state":"$state","engine":"fox","version":"0.2.0-guardian.1","api":$api,"mode":"guardian"""")
            if (running) sb.append(""","listen":"127.0.0.1:41824"""")
            if (!ok) sb.append(""","error":"failed","error_code":"$errorCode"""")
            lastError?.let { sb.append(""","last_error":{"code":"${it.first}","detail":"${it.second}"}""") }
            sb.append(""","credential_seq":$gen""")
            if (capability) {
                sb.append(""","instance":"$instance","capabilities":["credential_ack"],"credential":{"held":$held,"gen":$gen,"acked_gen":$ackedGen,"unacked":$unacked,"rotation_deferred":$deferred}""")
            }
            return sb.append("}").toString()
        }

        private fun reply(json: String) = FoxEngineReply(FoxIpc.coreReplyOk(json), json, null)

        override fun ensureLoaded(): FoxEngineReply {
            failLoad?.let { return FoxEngineReply(false, null, it) }
            loaded = true
            return FoxEngineReply(true, null, null)
        }

        override fun status(): FoxEngineReply {
            statusCalls++
            if (statusThrowsLikeJni) return FoxEngineReply(false, null, "E_IPC: NullPointerException: core returned no reply")
            garbageStatus?.let { return FoxEngineReply(FoxIpc.coreReplyOk(it), it, null) }
            return reply(statusJson())
        }

        override fun start(session: FoxSession): FoxEngineReply {
            val cfg = MiniJson.parse(session.configJson()) as Map<*, *>
            configs += cfg
            val g = cfg["guardian"] as Map<*, *>
            if (!capability && g.containsKey("credential_ack")) return reply(statusJson(false, "E_CONFIG"))
            if (running) return reply(statusJson(false, "E_STATE"))
            val cred = g["credential"] as Map<*, *>
            deferral = g["credential_ack"] == true
            fxaDuringStart?.let { rotate(it); fxaDuringStart = null } // stored at once, even if START fails
            startError?.let { lastError = it to "x"; return reply(statusJson(false, it)) }
            val supplied = cred["refresh_token"] as String?
            if (supplied != null && gen == ackedGen) { // no FxA output this START: adopt the app's token, acked by construction
                rotate(supplied); ackedGen = gen
            }
            check(token != null) { "a session token START must exchange (set fxaDuringStart)" }
            running = true
            lastError = null
            return reply(statusJson())
        }

        override fun stop(): FoxEngineReply {
            stops++
            running = false
            deferred = false
            if (!capability) { token = null } // 2.0: STOP destroys the core's copy
            return reply(statusJson())
        }

        override fun refresh(request: FoxRefreshRequest): FoxEngineReply {
            if (!running) return reply(statusJson(false, "E_STATE"))
            if (request.renew) {
                renews++
                if (capability && deferral && unacked) { deferred = true; return reply(statusJson()) }
                pendingNext?.let { rotate(it); pendingNext = null }
                deferred = false; lastError = null
            }
            return reply(statusJson())
        }

        override fun credentialAckSupported() = capability && loaded
        override fun coreApi() = if (loaded) api else 0
        override fun serviceInstance() = java.lang.Long.parseUnsignedLong(instance, 16)

        override fun takeCredential(): FoxTakenCredential {
            takes++
            failTakeOnce?.let { failTakeOnce = null; return FoxTakenCredential.failed(it) }
            val t = token ?: return FoxTakenCredential.parse(
                if (capability) """{"ok":false,"error":"no credential held","error_code":"E_STATE","instance":"$instance","gen":0,"seq":0}"""
                else """{"ok":false,"error":"no credential held","error_code":"E_STATE","seq":0}""",
            )
            val snap = if (capability) """{"ok":true,"instance":"$instance","gen":$gen,"seq":$gen,"acked":${gen <= ackedGen},"refresh_token":"$t"}"""
            else """{"ok":true,"seq":$gen,"refresh_token":"$t"}"""
            afterTakeSnapshot?.let { afterTakeSnapshot = null; it() }
            return FoxTakenCredential.parse(snap)
        }

        override fun ackCredential(instance: String, gen: Long, drop: Boolean): FoxAckReply {
            check(capability) { "ACK sent to a core without capability credential_ack" }
            onAck?.invoke()
            acks += Triple(instance, gen, drop)
            failNextAck?.let { failNextAck = null; return FoxAckReply.failed(it) }
            fun err(d: String) = FoxAckReply.parse("""{"ok":false,"error":"$d","error_code":"E_STATE","detail":"$d","instance":"${this.instance}","gen":$gen,"acked_gen":$ackedGen,"unacked":$unacked,"held":$held}""")
            if (instance != this.instance) return err("instance_mismatch")
            if (gen < 1 || gen > this.gen) return err("gen_unknown")
            if (drop) {
                if (gen != this.gen) return err("gen_not_newest")
                token = null
            } else if (gen > ackedGen) {
                ackedGen = gen
                if (!unacked) { deferred = false; if (lastError?.second == "credential_unacked") lastError = null }
            }
            return FoxAckReply.parse("""{"ok":true,"instance":"${this.instance}","gen":$gen,"acked_gen":$ackedGen,"unacked":$unacked,"held":$held}""")
        }
    }

    private fun options(c: FoxCredential, ack: Boolean) = FoxGuardianConfig(c, server = "127.0.0.1:9", startTimeoutMs = 1000, credentialAck = ack)

    private fun engine(core: FakeCore, v: FoxVault) = FoxGuardianEngine(core, v, ::options) { logs += it }

    private fun refreshOf(cfg: Map<*, *>) = ((cfg["guardian"] as Map<*, *>)["credential"] as Map<*, *>)["refresh_token"]
    private fun ackFlagOf(cfg: Map<*, *>) = (cfg["guardian"] as Map<*, *>)["credential_ack"]

    private fun vaultToken(v: FoxVault) = v.read()?.token
    private fun vaultGen(v: FoxVault) = (v.state() as VaultState.Ready).generation

    /// Vault holds refresh 1; session running on it (gen 1, acked by construction).
    private fun running(core: FakeCore = FakeCore(), v: FoxVault = open()): Triple<FakeCore, FoxVault, FoxGuardianEngine> {
        if (v.read() == null) v.store(StoredCredential(StoredCredential.Kind.REFRESH, Tokens.refresh(1)))
        val e = engine(core, v)
        val r = e.start()
        assertTrue("start: $r", r is FoxGuardianEngine.Result.Ok)
        assertEquals(if (core.capability) Outcome.Confirmed(Ack.ALREADY_ACKED) else Outcome.Unchanged, r.rotationOf())
        assertTrue("a token the app passed in is never ACKed", core.acks.isEmpty())
        return Triple(core, v, e)
    }

    private fun FoxGuardianEngine.Result.rotationOf(): Outcome? = when (this) {
        is FoxGuardianEngine.Result.Ok -> rotation
        is FoxGuardianEngine.Result.Failed -> rotation
    }

    private fun assertNoSecrets(vararg extra: Any?) {
        val secrets = (1..20).flatMap { listOf(Tokens.refresh(it), Tokens.session(it)) }
        val texts = logs + extra.map { it.toString() }
        for (t in texts) for (s in secrets) assertFalse("secret leaked into: $t", t.contains(s))
    }

    // ------------------------------------------------------------------ the matrix

    @Test fun m01_newToken_sessionExchangeAtStart_persistedThenAcked_credentialAckOptIn() {
        val v = open()
        v.store(StoredCredential(StoredCredential.Kind.SESSION, Tokens.session(1)))
        val core = FakeCore().apply { fxaDuringStart = Tokens.refresh(1) }
        val e = engine(core, v)
        val r = e.start()
        assertTrue("$r", r is FoxGuardianEngine.Result.Ok)
        assertEquals(true, ackFlagOf(core.configs.single()))
        assertEquals(Tokens.session(1), ((core.configs.single()["guardian"] as Map<*, *>)["credential"] as Map<*, *>)["session_token"])
        assertEquals(Tokens.refresh(1), vaultToken(v))
        assertEquals(StoredCredential.Kind.REFRESH, v.read()!!.kind)
        assertEquals(listOf(Triple(core.instance, 1L, false)), core.acks)
        assertFalse(core.unacked)
        val s = e.credentialState()
        assertEquals(true, s.held); assertEquals(1L, s.gen); assertEquals(1L, s.ackedGen); assertEquals(false, s.unacked)
        assertEquals("ready", s.vault)
        assertNoSecrets(r, s, e)
    }

    @Test fun m02_capabilityAbsent_noCredentialAckField_neverAnAck_legacyTakePersists() {
        val v = open()
        v.store(StoredCredential(StoredCredential.Kind.REFRESH, Tokens.refresh(1)))
        val core = FakeCore(capability = false)
        val e = engine(core, v)
        assertTrue(e.start() is FoxGuardianEngine.Result.Ok)
        assertNull("2.0 core: credential_ack must not be sent (E_CONFIG there)", ackFlagOf(core.configs.single()))
        core.fxaRefreshDue(Tokens.refresh(2)) // 2.0: no deferral, rotates at once
        val t = e.tick()
        assertTrue("$t", (t as FoxGuardianEngine.Result.Ok).rotation is Outcome.Persisted)
        assertEquals(Ack.NOT_SENT, (t.rotation as Outcome.Persisted).ack)
        assertEquals(Tokens.refresh(2), vaultToken(v))
        assertTrue("no ACK ever reaches a core without the capability", core.acks.isEmpty())
        assertEquals(0, core.renews)
        assertEquals(false, e.credentialState().capabilityAck)
    }

    @Test fun m03_deferredRotation_tickPersistsAcks_thenRenewRunsTheDeferredRefresh() {
        val (core, v, e) = running()
        core.fxaRefreshDue(Tokens.refresh(2)) // acked token spent at FxA → rotation, gen 2 unacked
        assertEquals(2L, core.gen)
        core.fxaRefreshDue(Tokens.refresh(3)) // next refresh due while gen 2 unacked → deferred
        assertTrue(core.deferred)
        assertEquals(2L, core.gen)
        val t = e.tick() as FoxGuardianEngine.Result.Ok
        assertEquals(Tokens.refresh(2), vaultToken(v))
        assertEquals(Triple(core.instance, 2L, false), core.acks.last())
        assertTrue("renew after ACK of a deferred rotation", t.renewed)
        assertEquals(1, core.renews)
        assertEquals("the deferred refresh ran: gen 3 now", 3L, core.gen)
        val t2 = e.tick() as FoxGuardianEngine.Result.Ok
        assertTrue(t2.rotation is Outcome.Persisted)
        assertEquals(Tokens.refresh(3), vaultToken(v))
        assertEquals(Triple(core.instance, 3L, false), core.acks.last())
        assertFalse("no renew without a deferral", t2.renewed)
        assertEquals(1, core.renews)
        assertNoSecrets(t, t2, e.credentialState())
    }

    @Test fun m04_persistFails_keystore_noAck_noRenew_thenRecovers() {
        val (core, v, e) = running()
        val g0 = vaultGen(v)
        core.fxaRefreshDue(Tokens.refresh(2)); core.fxaRefreshDue(Tokens.refresh(3))
        assertTrue(core.deferred)
        cipher.failSeal = CipherFailure.Kind.TRANSIENT
        val t = e.tick()
        assertTrue("$t", t is FoxGuardianEngine.Result.Failed && t.code == FoxGuardianEngine.E_VAULT)
        assertTrue("vault failure ⇒ NO ACK", core.acks.isEmpty())
        assertEquals("vault failure ⇒ NO renew", 0, core.renews)
        assertEquals(g0, vaultGen(v))
        assertTrue("the core keeps the token and does not rotate past it", core.unacked && core.deferred && core.gen == 2L)
        cipher.failSeal = null
        val t2 = e.tick() as FoxGuardianEngine.Result.Ok
        assertEquals(Tokens.refresh(2), vaultToken(v))
        assertEquals(1, core.acks.size)
        assertTrue(t2.renewed)
    }

    @Test fun m05_crashBeforePending_noAck_restartPersistsAndAcks() {
        var crash = false
        val v = open(faults = { p -> if (crash && p == VaultFaults.Point.PENDING_TMP_SYNCED) throw SimulatedCrash(p) })
        val (core, _, e) = running(v = v)
        crash = true
        core.fxaRefreshDue(Tokens.refresh(2))
        try {
            e.tick(); fail("crash expected")
        } catch (_: SimulatedCrash) {
        }
        assertTrue(core.acks.isEmpty())
        die(v); crash = false
        val v2 = open()
        assertEquals("the old token survives a crash before PENDING", Tokens.refresh(1), vaultToken(v2))
        val e2 = engine(core, v2)
        val t = e2.tick() as FoxGuardianEngine.Result.Ok
        assertTrue(t.rotation is Outcome.Persisted)
        assertEquals(Tokens.refresh(2), vaultToken(v2))
        assertEquals(listOf(Triple(core.instance, 2L, false)), core.acks)
    }

    @Test fun m06_crashAfterPending_rollsForwardOnOpen_restartConfirmsWithoutANewGeneration() {
        var crash = false
        val v = open(faults = { p -> if (crash && p == VaultFaults.Point.PENDING_RENAMED) throw SimulatedCrash(p) })
        val (core, _, e) = running(v = v)
        crash = true
        core.fxaRefreshDue(Tokens.refresh(2))
        try {
            e.tick(); fail("crash expected")
        } catch (_: SimulatedCrash) {
        }
        assertTrue(core.acks.isEmpty())
        die(v); crash = false
        val v2 = open()
        val g = (v2.state() as? VaultState.Ready)?.generation
        val e2 = engine(core, v2)
        val t = e2.tick() as FoxGuardianEngine.Result.Ok
        assertEquals(Tokens.refresh(2), vaultToken(v2))
        assertEquals(listOf(Triple(core.instance, 2L, false)), core.acks)
        if (vaultToken(v2) == Tokens.refresh(2) && g != null && t.rotation is Outcome.Confirmed) assertEquals(g, vaultGen(v2))
    }

    @Test fun m07_crashAfterCommitBeforeAck_restartAcksTheStoredTokenOnce() {
        val (core, v, e) = running()
        core.fxaRefreshDue(Tokens.refresh(2))
        core.onAck = { core.onAck = null; throw AppDeath() }
        try {
            e.tick(); fail("death expected")
        } catch (_: AppDeath) {
        }
        assertEquals(Tokens.refresh(2), vaultToken(v))
        assertTrue(core.unacked)
        val g = vaultGen(v)
        die(v)
        val v2 = open()
        val e2 = engine(core, v2)
        val t = e2.tick() as FoxGuardianEngine.Result.Ok
        assertEquals(Outcome.Confirmed(Ack.ACKED), t.rotation)
        assertEquals("no generation burned for the same token", g, vaultGen(v2))
        assertEquals(listOf(Triple(core.instance, 2L, false)), core.acks)
        assertFalse(core.unacked)
    }

    @Test fun m08_duplicateAck_isNeverSentTwice_andALateDuplicateIsIdempotentAtTheCore() {
        val (core, _, e) = running()
        core.fxaRefreshDue(Tokens.refresh(2))
        e.tick(); e.tick(); e.tick()
        assertEquals(1, core.acks.size)
        // a late duplicate of an older gen at the core: ok, no change (§9.6)
        val r = core.ackCredential(core.instance, 1, false)
        assertTrue(r.ok)
        assertEquals(2L, core.ackedGen)
    }

    @Test fun m09_duplicateTake_afterAFailedAck_sameTokenNoNewGeneration() {
        val (core, v, e) = running()
        core.fxaRefreshDue(Tokens.refresh(2))
        core.failNextAck = "E_IPC: timeout"
        val t = e.tick() as FoxGuardianEngine.Result.Ok
        assertEquals(Ack.FAILED, (t.rotation as Outcome.Persisted).ack)
        val g = vaultGen(v)
        val takes = core.takes
        val t2 = e.tick() as FoxGuardianEngine.Result.Ok
        assertEquals(takes + 1, core.takes)
        assertEquals(Outcome.Confirmed(Ack.ACKED), t2.rotation)
        assertEquals(g, vaultGen(v))
    }

    @Test fun m10_instanceChange_newProcessHoldsNothing_noAckToTheOldInstance_restartUsesTheVault() {
        val (core, v, e) = running()
        core.fxaRefreshDue(Tokens.refresh(2))
        e.tick()
        val old = core.instance
        core.die("00000000000000b2") // :fox killed (LMK / kill -9)
        val t = e.tick()
        assertTrue("a fresh :fox is not loaded: status says stopped, nothing held ($t)", t is FoxGuardianEngine.Result.Ok)
        assertTrue(core.acks.none { it.first != old })
        val s = e.start() as FoxGuardianEngine.Result.Ok
        assertEquals(Tokens.refresh(2), refreshOf(core.configs.last()))
        assertEquals(Outcome.Confirmed(Ack.ALREADY_ACKED), s.rotation)
        assertTrue("never an ACK to a dead instance", core.acks.all { it.first == old })
    }

    @Test fun m11_staleGen_ackCarriesTheTakesGen_aRaceRotationIsAckedOnlyAfterItsOwnTake() {
        val (core, v, e) = running()
        core.fxaRefreshDue(Tokens.refresh(2))
        // an FxA refresh already in flight lands between TAKE (gen 2) and ACK
        core.afterTakeSnapshot = { core.deferral = false; core.fxaRefreshDue(Tokens.refresh(3)) }
        e.tick()
        assertEquals("the ACK names the TAKE's gen, never the newer status gen", Triple(core.instance, 2L, false), core.acks.single())
        assertEquals(Tokens.refresh(2), vaultToken(v))
        assertEquals(3L, core.gen)
        assertTrue("gen 3 stays unacked until it is taken and committed", core.unacked)
        e.tick()
        assertEquals(listOf(2L, 3L), core.acks.map { it.second })
        assertEquals(Tokens.refresh(3), vaultToken(v))
        assertFalse(core.unacked)
        // a forged ACK of an unknown gen is refused by the core (gen_unknown)
        assertEquals(FoxAckReply.DETAIL_GEN_UNKNOWN, core.ackCredential(core.instance, 9, false).detail)
    }

    @Test fun m12_failedStart_fxaOutputHeld_isPersistedAndAcked_resultStaysAFailure() {
        val v = open()
        v.store(StoredCredential(StoredCredential.Kind.REFRESH, Tokens.refresh(1)))
        val core = FakeCore().apply { fxaDuringStart = Tokens.refresh(2); startError = "E_UPSTREAM" }
        val e = engine(core, v)
        val r = e.start()
        assertTrue("$r", r is FoxGuardianEngine.Result.Failed && r.code == "E_UPSTREAM" && r.failure == FoxFailure.UPSTREAM)
        assertEquals("§9.3: an FxA output of a failed START is not lost", Tokens.refresh(2), vaultToken(v))
        assertEquals(listOf(Triple(core.instance, 1L, false)), core.acks)
        assertFalse(core.running)
    }

    @Test fun m13_failedStart_noOutput_nothingPersisted_nothingAcked_startTokenNotAdopted() {
        val v = open()
        v.store(StoredCredential(StoredCredential.Kind.REFRESH, Tokens.refresh(1)))
        val g = vaultGen(v)
        val core = FakeCore().apply { startError = "E_AUTH" }
        val e = engine(core, v)
        val r = e.start() as FoxGuardianEngine.Result.Failed
        assertEquals("E_AUTH", r.code)
        assertEquals(FoxFailure.AUTH, r.failure)
        assertFalse(core.held)
        assertTrue(core.acks.isEmpty())
        assertEquals(g, vaultGen(v))
    }

    @Test fun m14_stopWithUnacked_takePersistAckBeforeStop_coreStopAfter() {
        val (core, v, e) = running()
        core.fxaRefreshDue(Tokens.refresh(2))
        var stopsAtAck = -1
        core.onAck = { stopsAtAck = core.stops }
        val r = e.stop() as FoxGuardianEngine.Result.Ok
        assertEquals("ACK strictly before STOP", 0, stopsAtAck)
        assertEquals(1, core.stops)
        assertEquals(Tokens.refresh(2), vaultToken(v))
        assertFalse(core.running)
        assertNoSecrets(r)
    }

    @Test fun m15_stopWithUnacked_vaultFails_21core_stopsAnyway_tokenKept_persistedAfterwards() {
        val (core, v, e) = running()
        core.fxaRefreshDue(Tokens.refresh(2))
        cipher.failSeal = CipherFailure.Kind.TRANSIENT
        val r = e.stop()
        assertTrue("$r", r is FoxGuardianEngine.Result.Ok)
        assertTrue(core.acks.isEmpty())
        assertTrue("2.1: STOP keeps the unacked token", core.held && core.unacked)
        cipher.failSeal = null
        val t = e.tick() as FoxGuardianEngine.Result.Ok
        assertTrue(t.rotation is Outcome.Persisted)
        assertEquals(Tokens.refresh(2), vaultToken(v))
        assertEquals(1, core.acks.size)
    }

    @Test fun m16_stopWithUnpersisted_vaultFails_20core_refusedUnlessForced() {
        val v = open()
        val core = FakeCore(capability = false)
        running(core, v)
        core.fxaRefreshDue(Tokens.refresh(2))
        cipher.failSeal = CipherFailure.Kind.TRANSIENT
        val e = engine(core, v)
        val r = e.stop()
        assertTrue("2.0 STOP would destroy an unpersisted rotation: $r", r is FoxGuardianEngine.Result.Failed && r.code == FoxGuardianEngine.E_VAULT)
        assertTrue(core.running)
        assertEquals(0, core.stops)
        val f = e.stop(force = true)
        assertTrue(f is FoxGuardianEngine.Result.Ok)
        assertEquals(1, core.stops)
    }

    @Test fun m17_appProcessRestart_runningCore_alreadyAcked_noAck_noNewGeneration() {
        val (core, v, _) = running()
        val g = vaultGen(v)
        die(v)
        val v2 = open()
        val e2 = engine(core, v2)
        val t = e2.tick() as FoxGuardianEngine.Result.Ok
        assertEquals(Outcome.Confirmed(Ack.ALREADY_ACKED), t.rotation)
        assertEquals(g, vaultGen(v2))
        assertTrue(core.acks.isEmpty())
    }

    @Test fun m18_networkLossDuringRotation_takeAndAckTransportFailuresAreRetried() {
        val (core, v, e) = running()
        core.fxaRefreshDue(Tokens.refresh(2))
        core.failTakeOnce = "E_IPC: timeout"
        val t = e.tick()
        assertTrue("$t", t is FoxGuardianEngine.Result.Failed && t.code == "E_IPC")
        assertTrue(core.acks.isEmpty())
        assertEquals(Tokens.refresh(1), vaultToken(v))
        core.failNextAck = "E_IPC: service died"
        e.tick()
        assertEquals(Tokens.refresh(2), vaultToken(v))
        assertTrue(core.unacked)
        e.tick()
        assertFalse(core.unacked)
        assertEquals(2, core.acks.size)
    }

    @Test fun m19_coreErrorsMapToCodes_andJniFailuresAreNeverSuccess() {
        val (core, _, e) = running()
        core.statusThrowsLikeJni = true
        val t = e.tick()
        assertTrue("$t", t is FoxGuardianEngine.Result.Failed && t.code == FoxFailurePolicy.E_IPC)
        core.statusThrowsLikeJni = false
        for (g in listOf("", "{", "[]", "null", """{"ok":"true","state":"running"}""", """{"state":"running"}""")) {
            core.garbageStatus = g
            assertTrue("garbage '$g' must not be success", e.tick() is FoxGuardianEngine.Result.Failed)
        }
        core.garbageStatus = null
        assertTrue(e.tick() is FoxGuardianEngine.Result.Ok)
        val v = open(at = File(tmp.root, "v2")).also { it.store(StoredCredential(StoredCredential.Kind.REFRESH, Tokens.refresh(1))) }
        val c2 = FakeCore().apply { failLoad = "E_LOAD: UnsatisfiedLinkError: dlopen failed" }
        val r = engine(c2, v).start() as FoxGuardianEngine.Result.Failed
        assertEquals(FoxFailurePolicy.E_LOAD, r.code)
        assertEquals(FoxFailure.LOAD_FAILED, r.failure)
        assertTrue(c2.configs.isEmpty())
    }

    @Test fun m20_keystoreKeyMissing_startRefusedBeforeStart_noCoreCall() {
        val v = open()
        v.store(StoredCredential(StoredCredential.Kind.REFRESH, Tokens.refresh(1)))
        cipher.failOpen = CipherFailure.Kind.KEY_MISSING
        val core = FakeCore()
        val r = engine(core, v).start()
        assertTrue("$r", r is FoxGuardianEngine.Result.Failed && r.code == FoxGuardianEngine.E_VAULT)
        assertTrue("no START without a readable vault credential", core.configs.isEmpty())
    }

    @Test fun m21_emptyVault_signInRequired_noStart() {
        val core = FakeCore()
        val r = engine(core, open()).start()
        assertTrue("$r", r is FoxGuardianEngine.Result.Failed && r.code == FoxFailurePolicy.E_AUTH)
        assertTrue(core.configs.isEmpty())
    }

    @Test fun m22_recoveryAfterCrash_unackedHeldBeforeStart_persistedAndAckedFirst_startUsesTheNewestToken() {
        // the app died after the core rotated (gen 2 unacked) and the session was stopped; :fox lives on
        val (core, v, e) = running()
        core.fxaRefreshDue(Tokens.refresh(2))
        core.running = false
        die(v)
        val v2 = open()
        assertEquals(Tokens.refresh(1), vaultToken(v2))
        val e2 = engine(core, v2)
        var startedBeforeAck = false
        core.onAck = { startedBeforeAck = core.configs.size > 1 }
        val r = e2.start() as FoxGuardianEngine.Result.Ok
        assertFalse("ACK of the held token BEFORE the new START", startedBeforeAck)
        assertEquals(Tokens.refresh(2), refreshOf(core.configs.last()))
        assertEquals(Tokens.refresh(2), vaultToken(v2))
        assertNoSecrets(r, e2)
    }

    @Test fun m23_recoveryBlocked_vaultFailsWithUnackedHeld_startNotSent() {
        val (core, _, e) = running()
        core.fxaRefreshDue(Tokens.refresh(2))
        core.running = false
        cipher.failSeal = CipherFailure.Kind.TRANSIENT
        val n = core.configs.size
        val r = e.start()
        assertTrue("$r", r is FoxGuardianEngine.Result.Failed && r.code == FoxGuardianEngine.E_VAULT)
        assertEquals("no START over an unpersisted newer token", n, core.configs.size)
        assertTrue(core.acks.isEmpty())
    }

    @Test fun m24_signOut_stop_dropAck_wipe() {
        val (core, v, e) = running()
        core.fxaRefreshDue(Tokens.refresh(2))
        e.tick()
        val r = e.signOut()
        assertTrue("$r", r is FoxGuardianEngine.Result.Ok)
        assertFalse(core.running)
        assertEquals(Triple(core.instance, 2L, true), core.acks.last())
        assertFalse("core copy dropped", core.held)
        assertTrue(v.state() is VaultState.Empty)
        assertEquals("empty", e.credentialState().vault)
    }

    @Test fun m25_signOut_coreGone_vaultStillWiped() {
        val (core, v, e) = running()
        core.die("00000000000000c3")
        val r = e.signOut()
        assertTrue("$r", r is FoxGuardianEngine.Result.Ok)
        assertTrue(v.state() is VaultState.Empty)
        assertTrue(core.acks.none { it.third })
    }

    @Test fun m26_startWhileRunning_refused_E_STATE() {
        val (core, _, e) = running()
        val r = e.start()
        assertTrue("$r", r is FoxGuardianEngine.Result.Failed && r.code == FoxFailurePolicy.E_STATE)
        assertEquals(1, core.configs.size)
    }

    @Test fun m27_api1Core_guardianRefusedLocally() {
        val v = open().also { it.store(StoredCredential(StoredCredential.Kind.REFRESH, Tokens.refresh(1))) }
        val core = FakeCore().apply { api = 1 }
        val r = engine(core, v).start()
        assertTrue("$r", r is FoxGuardianEngine.Result.Failed && r.code == FoxFailurePolicy.E_UNSUPPORTED)
        assertTrue(core.configs.isEmpty())
    }

    @Test fun m28_credentialStateAndLogsCarryNoToken() {
        val (core, _, e) = running()
        core.fxaRefreshDue(Tokens.refresh(2)); core.fxaRefreshDue(Tokens.refresh(3))
        val t = e.tick(); e.tick(); e.stop(); e.signOut()
        assertNoSecrets(t, e.credentialState(), e.credentialState().toMap(), e)
        assertTrue(logs.isNotEmpty())
    }
}
