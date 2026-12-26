package com.chakcaad.aethone.fox.vault

import com.chakcaad.aethone.fox.FoxCoreStatus
import com.chakcaad.aethone.fox.FoxFailurePolicy
import com.chakcaad.aethone.fox.FoxTakenCredential

/// The one core call rotation needs. Production: FoxCoreClient.takeCredential()
/// (wired by A4, not here). Tests: a scripted fake.
fun interface FoxCredentialPort {
    fun takeCredential(): FoxTakenCredential
}

/// M4 A1 — persists refresh-token rotations of the core into [FoxVault].
///
/// Core facts this is built on (CORE-API-2 §4/§7, docs/M4-A1-VAULT.md §4):
///  * credential_seq lives in the :fox process, restarts at 0 with it, and
///    increments only when the core's refresh token changes;
///  * FoxTakeCredential returns {seq, refresh_token}, is idempotent, and has
///    NO acknowledgement — the core never learns whether we persisted it.
///
/// Therefore seq is only a *hint* ("something may have changed"), compared
/// only within one :fox instance; the decision to write is made on the
/// token itself (constant-time compare with the committed one), and the
/// durable ordering is the vault's own generation, never the core's seq.
///
/// Protocol (all calls on the FoxEngine executor; also synchronized here):
///  * [onStatus]: seq changed within the instance, or a new instance →
///    TAKE → if the token differs from the committed one: PENDING(gen+1),
///    COMMITTED(gen+1) (FoxVault.beginRotation/commit).
///  * [beforeStop]: ALWAYS take (STOP/SHUTDOWN destroys the core's copy),
///    then the same persist step. The caller must not STOP if this returns
///    [Outcome.VaultFailed] while a session is still useful — see doc §4.4.
class FoxCredentialRotation(private val vault: FoxVault, private val port: FoxCredentialPort) {
    sealed class Outcome {
        /// Nothing to do (no seq change), or the core's token equals the committed one.
        object Unchanged : Outcome() {
            override fun toString() = "Unchanged"
        }

        data class Persisted(val generation: Long) : Outcome()

        /// The core holds no credential (E_STATE) — nothing to persist.
        object NothingHeld : Outcome() {
            override fun toString() = "NothingHeld"
        }

        /// TAKE failed for another reason; retry at the next tick. [code] is an E_* code only.
        data class TakeFailed(val code: String) : Outcome()

        /// The vault refused (RecoveryRequired / Unavailable / I/O). The token
        /// is NOT persisted; the core still holds it until STOP.
        data class VaultFailed(val reason: VaultException.Reason, val recovery: RecoveryReason?) : Outcome()
    }

    private var baselineInstance: Long? = null
    private var baselineSeq: Long? = null

    /// Feed every STATUS/START/REFRESH reply from :fox instance [coreInstance].
    @Synchronized
    fun onStatus(status: FoxCoreStatus, coreInstance: Long): Outcome {
        val seq = status.credentialSeq ?: return Outcome.Unchanged
        if (seq <= 0) return Outcome.Unchanged // core holds nothing (fresh :fox or after STOP)
        if (coreInstance == baselineInstance && seq == baselineSeq) return Outcome.Unchanged
        return takeAndPersist(coreInstance)
    }

    /// Call before STOP / SHUTDOWN / warm-idle retire of a guardian session.
    @Synchronized
    fun beforeStop(coreInstance: Long): Outcome = takeAndPersist(coreInstance)

    /// Forget the baseline (e.g. after STOP): the next nonzero seq triggers a take.
    @Synchronized
    fun reset() {
        baselineInstance = null
        baselineSeq = null
    }

    private fun takeAndPersist(coreInstance: Long): Outcome {
        val t = port.takeCredential()
        if (!t.ok) {
            val code = t.error?.substringBefore(':')?.takeIf { it.startsWith("E_") && it.length <= 32 } ?: FoxFailurePolicy.E_IPC
            return if (code == FoxFailurePolicy.E_STATE) Outcome.NothingHeld else Outcome.TakeFailed(code)
        }
        val token = t.refreshToken ?: return Outcome.TakeFailed(FoxFailurePolicy.E_IPC)
        val seq = t.seq ?: StoredCredential.UNKNOWN
        return try {
            val current = vault.read()
            if (current != null && current.kind == StoredCredential.Kind.REFRESH && current.sameToken(token)) {
                // same token: move the baseline, do not burn a generation
                baselineInstance = coreInstance
                baselineSeq = seq
                return Outcome.Unchanged
            }
            val ticket = vault.beginRotation(StoredCredential(StoredCredential.Kind.REFRESH, token, maxOf(seq, StoredCredential.UNKNOWN), coreInstance))
            vault.commit(ticket)
            baselineInstance = coreInstance
            baselineSeq = seq
            Outcome.Persisted(ticket.generation)
        } catch (e: VaultException) {
            Outcome.VaultFailed(e.reason, e.recovery)
        }
    }

    override fun toString() = "FoxCredentialRotation(baselineSeq=$baselineSeq)"
}
