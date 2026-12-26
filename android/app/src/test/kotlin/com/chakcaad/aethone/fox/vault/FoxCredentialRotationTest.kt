package com.chakcaad.aethone.fox.vault

import com.chakcaad.aethone.fox.FoxCoreStatus
import com.chakcaad.aethone.fox.FoxTakenCredential
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/// M4 A1 — rotation protocol: seq is a per-:fox-instance hint, the token
/// decides, the vault generation orders. Fake core port, fake cipher.
class FoxCredentialRotationTest {
    @get:Rule
    val tmp = TemporaryFolder()

    private lateinit var dir: File
    private val cipher = FakeCredentialCipher()
    private val sync = CountingDirSync()
    private val opened = mutableListOf<FoxVault>()

    /// Scripted core: what TAKE returns now.
    private class FakeCore : FoxCredentialPort {
        var seq = 0L
        var token: String? = null
        var error: String? = null
        var takes = 0

        override fun takeCredential(): FoxTakenCredential {
            takes++
            error?.let { return FoxTakenCredential.parse("""{"ok":false,"error_code":"$it","error":"x"}""") }
            val t = token ?: return FoxTakenCredential.parse("""{"ok":false,"error_code":"E_STATE","error":"no credential held"}""")
            return FoxTakenCredential.parse("""{"ok":true,"seq":$seq,"refresh_token":"$t"}""")
        }

        fun rotate(n: Int) {
            seq++
            token = Tokens.refresh(n)
        }
    }

    private val core = FakeCore()

    @Before
    fun setUp() {
        dir = File(tmp.root, "v")
    }

    @After
    fun tearDown() = opened.forEach { it.close() }

    private fun open(faults: VaultFaults? = null) = FoxVault.open(dir, cipher, sync, faults = faults).also { opened += it }

    private fun status(seq: Long?) = FoxCoreStatus(ok = true, state = FoxCoreStatus.STATE_RUNNING, mode = "guardian", credentialSeq = seq)

    @Test
    fun startWithStoredToken_firstSeq_takesButDoesNotBurnAGeneration() {
        val v = open()
        v.store(refresh(1))
        val r = FoxCredentialRotation(v, core)
        core.rotate(1) // core now holds the token we started it with: seq 1
        assertEquals(FoxCredentialRotation.Outcome.Unchanged, r.onStatus(status(1), coreInstance = 7))
        assertEquals(1, core.takes)
        assertEquals(1L, (v.state() as VaultState.Ready).generation)
        // same seq, same instance: no further take
        assertEquals(FoxCredentialRotation.Outcome.Unchanged, r.onStatus(status(1), 7))
        assertEquals(1, core.takes)
    }

    @Test
    fun seqChange_takes_writesPendingThenCommitted() {
        val v = open()
        v.store(refresh(1))
        val r = FoxCredentialRotation(v, core)
        core.rotate(1)
        r.onStatus(status(1), 7)
        core.rotate(2) // FxA rotated during renewal
        assertEquals(FoxCredentialRotation.Outcome.Persisted(2), r.onStatus(status(2), 7))
        assertEquals(StoredCredential(StoredCredential.Kind.REFRESH, Tokens.refresh(2), 2, 7), v.read())
        assertFalse(File(dir, FoxVault.PENDING_FILE).exists())
    }

    @Test
    fun newCoreInstance_seqRestart_isNotConfusedWithOldSeq() {
        val v = open()
        v.store(refresh(1))
        val r = FoxCredentialRotation(v, core)
        core.seq = 3; core.token = Tokens.refresh(3)
        assertEquals(FoxCredentialRotation.Outcome.Persisted(2), r.onStatus(status(3), 7))
        // :fox restarted: seq back to 1, holding the token we restarted it with
        core.seq = 1
        assertEquals(FoxCredentialRotation.Outcome.Unchanged, r.onStatus(status(1), 8))
        // rotation in the new instance at seq 2 (lower than the old 3) is still persisted
        core.rotate(4)
        assertEquals(FoxCredentialRotation.Outcome.Persisted(3), r.onStatus(status(2), 8))
        assertEquals(Tokens.refresh(4), v.read()!!.token)
    }

    @Test
    fun beforeStop_alwaysTakes() {
        val v = open()
        v.store(refresh(1))
        val r = FoxCredentialRotation(v, core)
        core.rotate(1)
        r.onStatus(status(1), 7)
        core.rotate(2) // rotated after our last STATUS poll
        assertEquals(FoxCredentialRotation.Outcome.Persisted(2), r.beforeStop(7))
        assertEquals(2, core.takes)
        assertEquals(FoxCredentialRotation.Outcome.Unchanged, r.beforeStop(7))
    }

    @Test
    fun takeFailures_areReported_vaultUntouched() {
        val v = open()
        v.store(refresh(1))
        val r = FoxCredentialRotation(v, core)
        assertEquals(FoxCredentialRotation.Outcome.NothingHeld, r.beforeStop(7))
        core.token = Tokens.refresh(2); core.seq = 1; core.error = "E_UNSUPPORTED"
        assertEquals(FoxCredentialRotation.Outcome.TakeFailed("E_UNSUPPORTED"), r.onStatus(status(1), 7))
        assertEquals(FoxCredentialRotation.Outcome.Unchanged, r.onStatus(status(0), 7))
        assertEquals(FoxCredentialRotation.Outcome.Unchanged, r.onStatus(status(null), 7))
        assertEquals(1L, (v.state() as VaultState.Ready).generation)
        assertEquals(Tokens.refresh(1), v.read()!!.token)
    }

    @Test
    fun vaultInRecovery_rotationRefused_neverReset() {
        val v = open()
        v.store(refresh(1))
        v.close()
        cipher.failOpen = CipherFailure.Kind.KEY_INVALIDATED
        val bad = open()
        val r = FoxCredentialRotation(bad, core)
        core.rotate(2)
        assertEquals(
            FoxCredentialRotation.Outcome.VaultFailed(VaultException.Reason.RECOVERY_REQUIRED, RecoveryReason.KEY_INVALIDATED),
            r.onStatus(status(1), 7),
        )
        assertEquals(0, cipher.keysDestroyed)
        assertEquals(RecoveryReason.KEY_INVALIDATED, (bad.state() as VaultState.RecoveryRequired).reason)
    }

    @Test
    fun crashAfterPendingWritten_rollsForwardToTheTakenToken() {
        var crash = false
        val v = open(faults = { p -> if (crash && p == VaultFaults.Point.PENDING_RENAMED) throw SimulatedCrash(p) })
        v.store(refresh(1))
        val r = FoxCredentialRotation(v, core)
        core.rotate(2)
        crash = true
        try {
            r.onStatus(status(1), 7); fail()
        } catch (_: SimulatedCrash) {
        }
        v.close()
        val again = open()
        assertEquals(2L, (again.state() as VaultState.Ready).generation)
        assertEquals(Tokens.refresh(2), again.read()!!.token)
    }

    @Test
    fun sessionTokenStored_thenExchangedRefresh_replacesIt() {
        val v = open()
        v.store(StoredCredential(StoredCredential.Kind.SESSION, Tokens.session(1)))
        val r = FoxCredentialRotation(v, core)
        core.rotate(1)
        assertEquals(FoxCredentialRotation.Outcome.Persisted(2), r.onStatus(status(1), 7))
        assertEquals(StoredCredential.Kind.REFRESH, v.read()!!.kind)
    }
}
