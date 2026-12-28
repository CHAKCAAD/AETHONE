package com.chakcaad.aethone.fox.vault

import com.chakcaad.aethone.fox.FoxAckReply
import com.chakcaad.aethone.fox.FoxCoreStatus
import com.chakcaad.aethone.fox.FoxFailurePolicy
import com.chakcaad.aethone.fox.FoxTakenCredential

/// The core calls rotation needs. Production: FoxCoreClient.takeCredential()
/// / ackCredential() (wired by A4, not here). Tests: a scripted fake.
fun interface FoxCredentialPort {
    fun takeCredential(): FoxTakenCredential

    /// CORE-API-2 rev 2.1 §9.6. Called ONLY after the vault commit returned
    /// (or the vault already held exactly this token) and only when the core
    /// reported capability credential_ack. Default: not wired.
    fun ackCredential(instance: String, gen: Long, drop: Boolean): FoxAckReply =
        FoxAckReply.failed("${FoxFailurePolicy.E_UNSUPPORTED}: ack-credential not wired")
}

/// M4 A1 + cycle 2 — persists refresh-token rotations of the core into
/// [FoxVault], and (core rev 2.1) acknowledges each durable token to the core.
///
/// Two core generations are supported behind the same object:
///
/// **2.0 (no capability `credential_ack`)** — CORE-API-2 §4/§7, vault doc §4:
/// credential_seq lives in the :fox process, restarts at 0 with it, and
/// FoxTakeCredential has NO acknowledgement. seq is only a hint compared
/// within one instance; the token itself decides (constant-time compare with
/// the committed one); the vault generation is the durable order. STOP
/// destroys the core's copy, so [beforeStop] must TAKE first.
///
/// **2.1 (Status `capabilities` ∋ `credential_ack`)** — CORE-API-2 §9:
/// every Status carries `instance` (16 hex, new per :fox process) and
/// `credential {held, gen, acked_gen, unacked}`; TAKE returns the token with
/// the `(instance, gen)` of the same snapshot; ACK `{instance, gen}` tells the
/// core it is durable. Protocol (§9.8):
///  * after every reply: `credential.unacked` or a new instance → TAKE →
///    vault PENDING/COMMITTED (only if the token differs) → ACK the TAKE's
///    `(instance, gen)` — strictly AFTER `commit` returned;
///  * a vault failure: NO ACK (the core keeps the token and, with
///    `guardian.credential_ack`, never spends past it);
///  * the vault already holds exactly that token (e.g. the app died after
///    commit and before ACK): no write, ACK only ([Outcome.Confirmed]);
///  * ACK answered `instance_mismatch`: the :fox process died after the TAKE;
///    the token is durable in the vault anyway, nothing else to do.
///
/// Call sites (FoxEngine executor; synchronized here as well): [onStatus]
/// for every STATUS/START/STOP/REFRESH reply, [afterStart] after every
/// successful START, [beforeStop] before every STOP / SHUTDOWN / retire.
class FoxCredentialRotation(private val vault: FoxVault, private val port: FoxCredentialPort) {
    /// What happened to the ACK of a token (rev 2.1).
    enum class Ack {
        /// 2.0 core / capability absent: no ACK exists.
        NOT_SENT,
        /// The core accepted the ACK.
        ACKED,
        /// TAKE said the core already counts this gen as acked (e.g. a token
        /// the app passed in itself): nothing to send.
        ALREADY_ACKED,
        /// `instance_mismatch`: the :fox process that handed the token out
        /// is gone. The token is durable in the vault; the new process holds
        /// nothing the app did not give it.
        STALE_INSTANCE,
        /// Any other ACK failure (IPC, gen_unknown …): retried at the next
        /// status (`credential.unacked` stays true).
        FAILED,
    }

    sealed class Outcome {
        /// Nothing to do (no change), or the core's token equals the committed one (2.0).
        object Unchanged : Outcome() {
            override fun toString() = "Unchanged"
        }

        /// A new token was committed as vault [generation]; [ack] = rev-2.1 ACK result.
        data class Persisted(val generation: Long, val ack: Ack = Ack.NOT_SENT) : Outcome()

        /// rev 2.1: the vault already held exactly this token (no generation
        /// burned); only the ACK was (re)sent.
        data class Confirmed(val ack: Ack) : Outcome()

        /// The core holds no credential (E_STATE) — nothing to persist.
        object NothingHeld : Outcome() {
            override fun toString() = "NothingHeld"
        }

        /// TAKE failed for another reason; retry at the next tick. [code] is an E_* code only.
        data class TakeFailed(val code: String) : Outcome()

        /// The vault refused (RecoveryRequired / Unavailable / I/O). The token
        /// is NOT persisted and NOT acked; the core still holds it (2.0: until
        /// STOP; 2.1: STOP keeps it too, only process death loses it).
        data class VaultFailed(val reason: VaultException.Reason, val recovery: RecoveryReason?) : Outcome()
    }

    private var baselineInstance: Long? = null
    private var baselineSeq: Long? = null
    /// rev 2.1: the core instance (hex) whose state was last reconciled.
    private var baselineCoreInstance: String? = null

    /// Feed every STATUS/START/STOP/REFRESH reply from :fox instance
    /// [coreInstance] (the service nonce; used when the reply has no 2.1
    /// `instance`).
    @Synchronized
    fun onStatus(status: FoxCoreStatus, coreInstance: Long): Outcome {
        val c = status.credential
        if (status.supportsCredentialAck && c != null && status.instance != null) {
            val instanceChanged = status.instance != baselineCoreInstance
            if (!c.held) {
                // a fresh :fox holds nothing it did not get from us
                baselineCoreInstance = status.instance
                return Outcome.Unchanged
            }
            if (!c.unacked && !instanceChanged) return Outcome.Unchanged
            return takeAndPersist(coreInstance, ackCapable = true)
        }
        val seq = status.credentialSeq ?: return Outcome.Unchanged
        if (seq <= 0) return Outcome.Unchanged // core holds nothing (fresh :fox or after STOP)
        if (coreInstance == baselineInstance && seq == baselineSeq) return Outcome.Unchanged
        return takeAndPersist(coreInstance, ackCapable = false)
    }

    /// After every successful START (a session-token exchange or an FxA
    /// rotation during START produced a token the vault does not have yet).
    @Synchronized
    fun afterStart(status: FoxCoreStatus, coreInstance: Long): Outcome {
        if (!status.ok) return Outcome.Unchanged
        return takeAndPersist(coreInstance, ackCapable = status.supportsCredentialAck && status.instance != null)
    }

    /// Before STOP / SHUTDOWN / warm-idle retire of a guardian session.
    /// [ackCapable] = the loaded core reported credential_ack (FoxCoreClient.credentialAckSupported()).
    @Synchronized
    fun beforeStop(coreInstance: Long, ackCapable: Boolean = false): Outcome = takeAndPersist(coreInstance, ackCapable)

    /// Sign-out (§9.8 step 4), after STOP: drop the core's copy (rev 2.1),
    /// then wipe the vault. The wipe happens whatever the core answers.
    @Synchronized
    fun signOut(ackCapable: Boolean): VaultState {
        if (ackCapable) {
            val t = port.takeCredential()
            if (t.ok && t.instance != null && t.gen != null) runCatching { port.ackCredential(t.instance, t.gen, true) }
        }
        reset()
        return vault.wipe()
    }

    /// Forget the baseline (e.g. after STOP): the next nonzero seq triggers a take.
    @Synchronized
    fun reset() {
        baselineInstance = null
        baselineSeq = null
        baselineCoreInstance = null
    }

    private fun takeAndPersist(coreInstance: Long, ackCapable: Boolean): Outcome {
        val t = port.takeCredential()
        if (!t.ok) {
            val code = t.error?.substringBefore(':')?.takeIf { it.startsWith("E_") && it.length <= 32 } ?: FoxFailurePolicy.E_IPC
            if (code == FoxFailurePolicy.E_STATE && t.instance != null) baselineCoreInstance = t.instance
            return if (code == FoxFailurePolicy.E_STATE) Outcome.NothingHeld else Outcome.TakeFailed(code)
        }
        val token = t.refreshToken ?: return Outcome.TakeFailed(FoxFailurePolicy.E_IPC)
        // rev 2.1 needs the snapshot's (instance, gen) to ACK; without it this is a 2.0 take
        val v21 = ackCapable && t.instance != null && t.gen != null
        val instance = (if (v21) t.instanceId() else null) ?: coreInstance
        val seq = (if (v21) t.gen else t.seq) ?: StoredCredential.UNKNOWN
        val ticketGeneration: Long?
        try {
            val current = vault.read()
            if (current != null && current.kind == StoredCredential.Kind.REFRESH && current.sameToken(token)) {
                // same token: move the baseline, do not burn a generation
                ticketGeneration = null
            } else {
                val ticket = vault.beginRotation(StoredCredential(StoredCredential.Kind.REFRESH, token, maxOf(seq, StoredCredential.UNKNOWN), instance))
                vault.commit(ticket)
                ticketGeneration = ticket.generation
            }
        } catch (e: VaultException) {
            // never ACK what is not durable
            return Outcome.VaultFailed(e.reason, e.recovery)
        }
        baselineInstance = coreInstance
        baselineSeq = seq
        if (v21) baselineCoreInstance = t.instance
        // durable now (committed, or already committed): only now may the core learn it
        val ack = if (!v21) Ack.NOT_SENT else if (ticketGeneration == null && t.acked == true) Ack.ALREADY_ACKED else sendAck(t)
        return when {
            ticketGeneration != null -> Outcome.Persisted(ticketGeneration, ack)
            v21 -> Outcome.Confirmed(ack)
            else -> Outcome.Unchanged
        }
    }

    private fun sendAck(t: FoxTakenCredential): Ack {
        val r = port.ackCredential(t.instance!!, t.gen!!, false)
        return when {
            r.ok -> Ack.ACKED
            r.instanceMismatch -> Ack.STALE_INSTANCE
            else -> Ack.FAILED
        }
    }

    override fun toString() = "FoxCredentialRotation(baselineSeq=$baselineSeq, baselineCoreInstance=$baselineCoreInstance)"

    companion object {
        /// May the caller STOP now after [beforeStop] returned [o]? A 2.0 core
        /// destroys its copy on STOP, so STOP after a failed take/persist would
        /// lose a rotation; a 2.1 core (§9.3) keeps unacked tokens across STOP.
        fun mayStop(o: Outcome, ackCapable: Boolean): Boolean =
            ackCapable || (o !is Outcome.VaultFailed && o !is Outcome.TakeFailed)
    }
}
