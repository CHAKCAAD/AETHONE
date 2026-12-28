package com.chakcaad.aethone.fox.vault

import com.chakcaad.aethone.fox.FoxAckReply
import com.chakcaad.aethone.fox.FoxCoreStatus
import com.chakcaad.aethone.fox.FoxTakenCredential
import com.chakcaad.aethone.fox.vault.FoxCredentialRotation.Ack
import com.chakcaad.aethone.fox.vault.FoxCredentialRotation.Outcome
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/// Fox cycle 2 — FoxCredentialRotation against a fake core that implements
/// CORE-API-2 rev 2.1 §9 (fox-core m4.2-credential, docs/CORE-API-2.md
/// §9.2–§9.8): instance + gen, TAKE snapshot, ACK only after the vault
/// commit, STOP keeps unacked tokens, a new :fox process holds nothing.
/// Crash points: before persist, after persist before ACK, STOP with an
/// unacked token, instance change (incl. death between TAKE and ACK).
class FoxCredentialAckRotationTest {
    @get:Rule val tmp = TemporaryFolder()

    private val dir by lazy { File(tmp.root, "v") }
    private val cipher = FakeCredentialCipher()
    private val sync = CountingDirSync()
    private val opened = mutableListOf<FoxVault>()

    @After fun tearDown() = opened.forEach { it.close() }

    private fun open(faults: VaultFaults? = null) = FoxVault.open(dir, cipher, sync, faults = faults).also { opened += it }

    class AppDeath : RuntimeException("simulated main-process death")

    /// §9.3 state machine of one libfoxcore process (in memory only).
    class Core21(var instance: String = "00000000000000a1", var capability: Boolean = true) : FoxCredentialPort {
        var gen = 0L
        var token: String? = null
        var ackedGen = 0L
        var takes = 0
        val acks = mutableListOf<Triple<String, Long, Boolean>>()
        /// Runs when an ACK arrives, before the core processes it (checks / faults).
        var onAck: (() -> Unit)? = null
        var failNextAck: String? = null

        /// The app STARTs with [t] (acked by construction, §9.2).
        fun startWith(t: String) {
            if (t != token) { gen++; token = t }
            ackedGen = gen
        }

        /// FxA rotation inside the core (renewal / exchange).
        fun rotate(n: Int) { gen++; token = Tokens.refresh(n) }

        /// FoxStop: never discards an unacknowledged token (§9.3).
        fun stop() = Unit

        /// :fox process death + relaunch: new instance, nothing held.
        fun die(newInstance: String) { instance = newInstance; gen = 0; token = null; ackedGen = 0 }

        val held get() = token != null
        val unacked get() = held && gen > ackedGen

        fun statusJson(state: String = "running"): String {
            if (!capability) return """{"ok":true,"state":"$state","api":2,"mode":"guardian","credential_seq":$gen}"""
            return """{"ok":true,"state":"$state","api":2,"mode":"guardian","instance":"$instance","capabilities":["credential_ack"],"credential_seq":$gen,""" +
                """"credential":{"held":$held,"gen":$gen,"acked_gen":$ackedGen,"unacked":$unacked,"rotation_deferred":false}}"""
        }

        fun status(state: String = "running") = FoxCoreStatus.parse(statusJson(state))!!

        override fun takeCredential(): FoxTakenCredential {
            takes++
            val t = token ?: return FoxTakenCredential.parse(
                if (capability) """{"ok":false,"error":"no credential held","error_code":"E_STATE","instance":"$instance","gen":0,"seq":0}"""
                else """{"ok":false,"error":"no credential held","error_code":"E_STATE","seq":0}""",
            )
            return FoxTakenCredential.parse(
                if (capability) """{"ok":true,"instance":"$instance","gen":$gen,"seq":$gen,"acked":${gen <= ackedGen},"refresh_token":"$t"}"""
                else """{"ok":true,"seq":$gen,"refresh_token":"$t"}""",
            )
        }

        override fun ackCredential(instance: String, gen: Long, drop: Boolean): FoxAckReply {
            check(capability) { "ACK sent to a 2.0 core" }
            onAck?.invoke()
            acks += Triple(instance, gen, drop)
            failNextAck?.let { failNextAck = null; return FoxAckReply.parse("""{"ok":false,"error":"x","error_code":"$it"}""") }
            fun err(d: String) = FoxAckReply.parse("""{"ok":false,"error":"$d","error_code":"E_STATE","detail":"$d","instance":"${this.instance}","gen":$gen,"acked_gen":$ackedGen,"unacked":$unacked,"held":$held}""")
            if (instance != this.instance) return err("instance_mismatch")
            if (gen < 1 || gen > this.gen) return err("gen_unknown")
            if (drop) {
                if (gen != this.gen) return err("gen_not_newest")
                token = null
            } else if (gen > ackedGen) {
                ackedGen = gen
            }
            return FoxAckReply.parse("""{"ok":true,"instance":"${this.instance}","gen":$gen,"acked_gen":$ackedGen,"unacked":$unacked,"held":$held}""")
        }
    }

    private fun id(hex: String) = java.lang.Long.parseUnsignedLong(hex, 16)

    /// Session up on vault token 1 (gen 1, acked): the common starting point.
    private fun running(v: FoxVault, core: Core21): FoxCredentialRotation {
        v.store(refresh(1))
        core.startWith(Tokens.refresh(1))
        val r = FoxCredentialRotation(v, core)
        assertEquals(Outcome.Confirmed(Ack.ALREADY_ACKED), r.afterStart(core.status(), 7))
        assertTrue(core.acks.isEmpty())
        return r
    }

    @Test fun rotationIsPersistedThenAcked_ackStrictlyAfterCommit() {
        val v = open()
        val core = Core21()
        val r = running(v, core)
        core.rotate(2)
        core.onAck = { assertEquals("ACK only after commit", Tokens.refresh(2), v.read()!!.token) }
        assertEquals(Outcome.Persisted(2, Ack.ACKED), r.onStatus(core.status(), 7))
        assertEquals(listOf(Triple(core.instance, 2L, false)), core.acks)
        assertFalse(core.unacked)
        assertEquals(StoredCredential(StoredCredential.Kind.REFRESH, Tokens.refresh(2), 2, id(core.instance)), v.read())
        // nothing due any more: no TAKE
        val takes = core.takes
        assertEquals(Outcome.Unchanged, r.onStatus(core.status(), 7))
        assertEquals(takes, core.takes)
        assertFalse(File(dir, FoxVault.PENDING_FILE).exists())
    }

    @Test fun crashBeforePersist_noAck_tokenRecoveredOnRestart() {
        var crash = false
        val v = open(faults = { p -> if (crash && p == VaultFaults.Point.PENDING_TMP_SYNCED) throw SimulatedCrash(p) })
        val core = Core21()
        val r = running(v, core)
        core.rotate(2)
        crash = true
        try {
            r.onStatus(core.status(), 7); fail("crash expected")
        } catch (_: SimulatedCrash) {
        }
        assertTrue("never ACK what is not durable", core.acks.isEmpty())
        assertTrue("the core still holds the unacked token", core.unacked)
        v.close()
        // main process restarts: vault rolled back to gen 1, fresh rotation object
        val again = open()
        assertEquals(Tokens.refresh(1), again.read()!!.token)
        val r2 = FoxCredentialRotation(again, core)
        assertEquals(Outcome.Persisted(2, Ack.ACKED), r2.onStatus(core.status(), 7))
        assertEquals(Tokens.refresh(2), again.read()!!.token)
        assertFalse(core.unacked)
    }

    @Test fun crashAfterPendingRename_rollsForward_thenConfirmedWithoutBurningAGeneration() {
        var crash = false
        val v = open(faults = { p -> if (crash && p == VaultFaults.Point.PENDING_RENAMED) throw SimulatedCrash(p) })
        val core = Core21()
        val r = running(v, core)
        core.rotate(2)
        crash = true
        runCatching { r.onStatus(core.status(), 7) }
        assertTrue(core.acks.isEmpty())
        v.close()
        val again = open()
        assertEquals(2L, (again.state() as VaultState.Ready).generation)
        assertEquals(Outcome.Confirmed(Ack.ACKED), FoxCredentialRotation(again, core).onStatus(core.status(), 7))
        assertEquals(2L, (again.state() as VaultState.Ready).generation)
        assertFalse(core.unacked)
    }

    @Test fun crashAfterPersistBeforeAck_restartAcksTheStoredToken() {
        val v = open()
        val core = Core21()
        val r = running(v, core)
        core.rotate(2)
        core.onAck = { throw AppDeath() }
        try {
            r.onStatus(core.status(), 7); fail("app death expected")
        } catch (_: AppDeath) {
        }
        assertEquals("persisted before the ACK", Tokens.refresh(2), v.read()!!.token)
        assertTrue("core never saw the ACK", core.unacked)
        core.onAck = null
        val r2 = FoxCredentialRotation(v, core) // restarted main process, no baseline
        assertEquals(Outcome.Confirmed(Ack.ACKED), r2.onStatus(core.status(), 7))
        assertEquals(2L, (v.state() as VaultState.Ready).generation)
        assertFalse(core.unacked)
    }

    @Test fun stopWithAnUnackedToken_takenPersistedAckedBeforeStop() {
        val v = open()
        val core = Core21()
        val r = running(v, core)
        core.rotate(2) // after the last poll
        val o = r.beforeStop(7, ackCapable = true)
        assertEquals(Outcome.Persisted(2, Ack.ACKED), o)
        assertTrue(FoxCredentialRotation.mayStop(o, true))
        core.stop()
        assertEquals(Outcome.Unchanged, r.onStatus(core.status("stopped"), 7))
        assertEquals(Tokens.refresh(2), v.read()!!.token)
    }

    @Test fun vaultFailsBeforeStop_noAck_coreKeepsTokenAcrossStop_persistedLater() {
        val v = open()
        val core = Core21()
        val r = running(v, core)
        core.rotate(2)
        cipher.failSeal = CipherFailure.Kind.TRANSIENT
        val o = r.beforeStop(7, ackCapable = true)
        assertEquals(Outcome.VaultFailed(VaultException.Reason.UNAVAILABLE, null), o)
        assertTrue(core.acks.isEmpty())
        assertTrue("2.1: STOP keeps the unacked token", FoxCredentialRotation.mayStop(o, true))
        assertFalse("2.0: STOP would destroy it", FoxCredentialRotation.mayStop(o, false))
        core.stop()
        cipher.failSeal = null
        assertEquals(Outcome.Persisted(2, Ack.ACKED), r.onStatus(core.status("stopped"), 7))
        assertEquals(Tokens.refresh(2), v.read()!!.token)
    }

    @Test fun instanceChange_newProcessHoldsNothing_restartConfirmed_rotationAckedOnNewInstance() {
        val v = open()
        val core = Core21()
        val r = running(v, core)
        core.rotate(2)
        assertEquals(Outcome.Persisted(2, Ack.ACKED), r.onStatus(core.status(), 7))
        core.die("00000000000000b2")
        val takes = core.takes
        assertEquals("new instance, nothing held: no TAKE", Outcome.Unchanged, r.onStatus(core.status("stopped"), 8))
        assertEquals(takes, core.takes)
        // app restarts the session with the vault token
        core.startWith(v.read()!!.token)
        assertEquals(Outcome.Confirmed(Ack.ALREADY_ACKED), r.afterStart(core.status(), 8))
        core.rotate(3)
        assertEquals(Outcome.Persisted(3, Ack.ACKED), r.onStatus(core.status(), 8))
        assertEquals(Triple("00000000000000b2", 2L, false), core.acks.last())
        assertEquals(id("00000000000000b2"), v.read()!!.coreInstance)
    }

    @Test fun processDiesBetweenTakeAndAck_staleInstance_tokenStillDurable() {
        val v = open()
        val core = Core21()
        val r = running(v, core)
        core.rotate(2)
        core.onAck = { core.die("00000000000000c3") }
        assertEquals(Outcome.Persisted(2, Ack.STALE_INSTANCE), r.onStatus(core.status(), 7))
        assertEquals(Tokens.refresh(2), v.read()!!.token)
        core.onAck = null
        assertEquals(Outcome.Unchanged, r.onStatus(core.status("stopped"), 8))
    }

    @Test fun failedAckIsRetriedAtTheNextStatusWithoutANewGeneration() {
        val v = open()
        val core = Core21()
        val r = running(v, core)
        core.rotate(2)
        core.failNextAck = "E_IPC"
        assertEquals(Outcome.Persisted(2, Ack.FAILED), r.onStatus(core.status(), 7))
        assertTrue(core.unacked)
        assertEquals(Outcome.Confirmed(Ack.ACKED), r.onStatus(core.status(), 7))
        assertEquals(2L, (v.state() as VaultState.Ready).generation)
        assertFalse(core.unacked)
    }

    @Test fun core20NeverReceivesAnAck_legacySeqProtocolUnchanged() {
        val v = open()
        val core = Core21(capability = false)
        v.store(refresh(1))
        core.startWith(Tokens.refresh(1))
        val r = FoxCredentialRotation(v, core)
        assertEquals(Outcome.Unchanged, r.afterStart(core.status(), 7))
        core.rotate(2)
        assertEquals(Outcome.Persisted(2), r.onStatus(core.status(), 7))
        core.rotate(3)
        assertEquals(Outcome.Persisted(3), r.beforeStop(7))
        assertTrue(core.acks.isEmpty())
        assertEquals(Ack.NOT_SENT, (r.beforeStop(7) as? Outcome.Persisted)?.ack ?: Ack.NOT_SENT)
        assertTrue(core.acks.isEmpty())
    }

    @Test fun signOutDropsTheCoreCopyAndWipesTheVault() {
        val v = open()
        val core = Core21()
        val r = running(v, core)
        core.rotate(2)
        r.onStatus(core.status(), 7)
        core.stop()
        val st = r.signOut(ackCapable = true)
        assertTrue(st is VaultState.Empty)
        assertEquals(Triple(core.instance, 2L, true), core.acks.last())
        assertFalse(core.held)
        assertEquals(Outcome.NothingHeld, r.beforeStop(7, ackCapable = true))
    }
}
