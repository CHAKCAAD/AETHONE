package com.chakcaad.aethone.fox

import com.chakcaad.aethone.fox.vault.FoxCredentialPort
import com.chakcaad.aethone.fox.vault.FoxCredentialRotation
import com.chakcaad.aethone.fox.vault.FoxCredentialRotation.Ack
import com.chakcaad.aethone.fox.vault.FoxCredentialRotation.Outcome
import com.chakcaad.aethone.fox.vault.FoxVault
import com.chakcaad.aethone.fox.vault.StoredCredential
import com.chakcaad.aethone.fox.vault.VaultException
import com.chakcaad.aethone.fox.vault.VaultState

/// One reply of the :fox core as the engine sees it. [json] is a
/// Start/Stop/Status/Refresh Status JSON (never a TAKE reply: TAKE goes
/// through [FoxCredentialPort.takeCredential], whose result is redacted).
data class FoxEngineReply(val ok: Boolean, val json: String?, val error: String?, val serviceDied: Boolean = false) {
    override fun toString() = "FoxEngineReply(ok=$ok, json=${FoxRedact.json(json)}, error=${FoxRedact.json(error)}, serviceDied=$serviceDied)"
}

/// The :fox calls the guardian engine needs. Production: [FoxCoreClientEngineCore]
/// over [FoxCoreClient]; tests: a fake core implementing CORE-API-2 rev 2.1 §9.
interface FoxEngineCore : FoxCredentialPort {
    /// Bind + LOAD (contract-checked) unless the core is already loaded in the bound :fox.
    fun ensureLoaded(): FoxEngineReply
    fun status(): FoxEngineReply
    fun start(session: FoxSession): FoxEngineReply
    fun stop(): FoxEngineReply
    fun refresh(request: FoxRefreshRequest): FoxEngineReply
    /// The core loaded in the CURRENT :fox reported capability credential_ack.
    fun credentialAckSupported(): Boolean
    /// core_api of the core loaded in the current :fox (0 = none).
    fun coreApi(): Int
    /// FoxIpc nonce of the bound :fox process (0 = none) — the vault's
    /// coreInstance for a 2.0 core that has no `instance` field.
    fun serviceInstance(): Long

    /// M4.3 sync: the core reported that the session it ran is over without
    /// a STOP from us (fatal upstream error, stopped state). Production
    /// releases the 1824 Shield guard and forgets the client's session
    /// ([FoxCoreClient.sessionEndedByCore]); STOP, unbind and :fox death
    /// already release it inside FoxCoreClient.
    fun sessionEnded() {}
}

/// Credential state the UI/diagnostics may show (CORE-API-2 §9.4 + vault).
/// Holds NO token: every field is a flag, a counter or an id.
data class FoxCredentialState(
    val capabilityAck: Boolean,
    val instance: String?,
    val held: Boolean?,
    val gen: Long?,
    val ackedGen: Long?,
    val unacked: Boolean?,
    val rotationDeferred: Boolean?,
    val vaultGeneration: Long?,
    val vault: String,
    val lastOutcome: String,
) {
    fun toMap(): Map<String, Any?> = linkedMapOf(
        "capability_credential_ack" to capabilityAck, "instance" to instance, "held" to held, "gen" to gen,
        "acked_gen" to ackedGen, "unacked" to unacked, "rotation_deferred" to rotationDeferred,
        "vault_generation" to vaultGeneration, "vault" to vault, "last_outcome" to lastOutcome,
    )
}

/// M4.3 Workstream A — drives ONE guardian session of the bundled core
/// (core_api 2 rev 2.1) and keeps its refresh token durable in [FoxVault]:
/// the CORE-API-2 §9.8 app protocol on top of [FoxCredentialRotation].
///
/// Lifecycle (every public call is serialised on this object):
///  * [start]: load → STATUS → if the core holds an unacked token (a crash
///    left one behind in this :fox) TAKE → vault → ACK **before** anything
///    else → read the committed vault credential → START with
///    `guardian.credential_ack:true` ONLY when the loaded core reports the
///    capability → after a successful START TAKE (session-token exchange or
///    an FxA rotation during START) → vault → ACK; a FAILED start's reply is
///    reconciled too (§9.3: FxA outputs of a failed START are held).
///  * [tick] (status poll): STATUS → unacked or new instance → TAKE → vault
///    PENDING → COMMIT → ACK(instance, gen of THAT take) → when the status
///    said `rotation_deferred`, FoxRefresh{renew:true} so the deferred FxA
///    refresh runs now instead of at the next ≥30 s retry.
///  * [stop]: TAKE+persist before STOP; a 2.0 core (no capability) destroys
///    its copy on STOP, so a failed persist refuses the STOP unless forced.
///  * [signOut]: STOP → TAKE → ACK{drop:true} → vault wipe (whatever the core says).
///
/// Invariants: an ACK is only ever sent for the (instance, gen) of a TAKE
/// whose token is committed in the vault (FoxCredentialRotation); a vault
/// failure means no ACK and no renew; a core without the capability never
/// sees an ACK nor `credential_ack`; no token is ever logged or returned
/// (results carry E_* codes, [FoxCredentialState] carries flags/counters).
class FoxGuardianEngine(
    private val core: FoxEngineCore,
    private val vault: FoxVault,
    /// Builds the guardian options for a credential; the Boolean is the
    /// `credential_ack` opt-in (true only with the capability).
    private val options: (FoxCredential, Boolean) -> FoxGuardianConfig,
    /// M4.3 sync: network side of the session (DNS plan + memory, follower).
    /// null = the caller builds the options itself (tests, instrumented rows).
    private val net: FoxGuardianNet? = null,
    private val log: (String) -> Unit = {},
) {
    /// M4.3 sync: options come from [FoxStartConfigBuilder.guardian] through
    /// [net] (underlay probe, DoH memory, `credential_ack` = capability).
    constructor(core: FoxEngineCore, vault: FoxVault, net: FoxGuardianNet, log: (String) -> Unit = {}) :
        this(core, vault, net::options, net, log)

    init {
        net?.attach { d, n -> onNetworkChange(d, n) }
    }

    sealed class Result {
        abstract val status: FoxCoreStatus?

        data class Ok(override val status: FoxCoreStatus?, val rotation: Outcome? = null, val renewed: Boolean = false) : Result()

        /// [code] is an E_* code only; [detail] never holds a secret.
        data class Failed(val code: String, val detail: String, override val status: FoxCoreStatus? = null, val rotation: Outcome? = null) : Result() {
            val failure: FoxFailure? get() = FoxFailurePolicy.classifyCode(code)
        }
    }

    companion object {
        /// The vault refused (recovery required / unavailable / I/O). Not a core failure.
        const val E_VAULT = "E_VAULT"
        /// No committed credential in the vault: sign in first.
        const val E_SIGN_IN = "E_AUTH"

        /// "E_X: detail" → E_X (only well-formed short codes), else E_IPC.
        fun codeOf(error: String?): String =
            error?.substringBefore(':')?.trim()?.takeIf { it.startsWith("E_") && it.length <= 32 && it.all { c -> c in 'A'..'Z' || c == '_' } } ?: FoxFailurePolicy.E_IPC
    }

    private val rotation = FoxCredentialRotation(vault, core)

    @Volatile private var last: FoxCoreStatus? = null
    @Volatile private var lastOutcome: Outcome? = null
    @Volatile var renewsSent: Int = 0
        private set

    /// A guardian session we started is (as far as we know) running.
    @Volatile private var sessionUp = false

    /// Every end of OUR session: follower off, guard released (via the core).
    private fun endSession(byCore: Boolean) {
        val was = sessionUp
        sessionUp = false
        net?.onSessionEnded()
        if (was && byCore) {
            core.sessionEnded()
            log("session ended by the core: follower stopped, guard released")
        }
    }

    /// A Status reply of the current :fox says our session is gone.
    private fun noteStatus(st: FoxCoreStatus?, r: FoxEngineReply) {
        if (!sessionUp) return
        if (r.serviceDied) { endSession(byCore = false); return } // FoxCoreClient released on death
        if (st != null && !st.running && st.state != FoxCoreStatus.STATE_STARTING) endSession(byCore = true)
    }

    private fun ackCapable(st: FoxCoreStatus?): Boolean = st != null && core.credentialAckSupported() && st.supportsCredentialAck && st.instance != null

    private fun parse(r: FoxEngineReply): FoxCoreStatus? = if (r.json == null) null else FoxCoreStatus.parse(r.json)

    private fun failed(r: FoxEngineReply, st: FoxCoreStatus?, rot: Outcome? = null): Result.Failed {
        val code = st?.errorCode?.takeIf { it.startsWith("E_") && it.length <= 32 } ?: codeOf(r.error)
        val detail = FoxRedact.json(r.error ?: st?.error ?: "failed")!!.take(300)
        return Result.Failed(code, detail, st, rot)
    }

    private fun note(o: Outcome?) {
        if (o != null) {
            lastOutcome = o
            log("rotation: $o") // Outcome.toString carries no token
        }
    }

    private fun Outcome.ack(): Ack? = when (this) {
        is Outcome.Persisted -> ack
        is Outcome.Confirmed -> ack
        else -> null
    }

    /// A rotation that left the core's newest token NOT durable+acked.
    private fun Outcome.blocksStart(ackCap: Boolean): Boolean = when (this) {
        is Outcome.VaultFailed, is Outcome.TakeFailed -> true
        // ACK failed (IPC, gen_unknown): the core still counts it unacked;
        // starting is safe (the vault has it) but deferral would block — retry first.
        is Outcome.Persisted -> ackCap && ack == Ack.FAILED
        is Outcome.Confirmed -> ackCap && ack == Ack.FAILED
        else -> false
    }

    private fun rotationFailure(o: Outcome, st: FoxCoreStatus?): Result.Failed = when (o) {
        is Outcome.VaultFailed -> Result.Failed(E_VAULT, "vault ${o.reason}${o.recovery?.let { " ($it)" } ?: ""}: rotation not persisted, not acked", st, o)
        is Outcome.TakeFailed -> Result.Failed(o.code, "take-credential failed", st, o)
        else -> Result.Failed(FoxFailurePolicy.E_STATE, "credential ack failed: $o", st, o)
    }

    /// §9.8 step 1 on any Status-shaped reply of the CURRENT :fox, then the
    /// renew of a deferred rotation once its token is acked.
    private fun reconcile(st: FoxCoreStatus, afterStart: Boolean = false): Pair<Outcome, Boolean> {
        val inst = core.serviceInstance()
        val o = if (afterStart) rotation.afterStart(st, inst) else rotation.onStatus(st, inst)
        note(o)
        val renewed = renewIfDeferred(st, o)
        // the reply that triggered the TAKE predates the ACK: re-read (STATUS never
        // blocks) so credentialState() shows the acked gen, not the stale one
        if (!renewed && o.ack() == Ack.ACKED) parse(core.status())?.let { last = it }
        return o to renewed
    }

    /// `rotation_deferred` clears with the ACK, so the flag of the reply that
    /// triggered the TAKE decides. Only after a successful ACK of a durable
    /// token, only for a running guardian session; a vault failure never gets here.
    private fun renewIfDeferred(st: FoxCoreStatus, o: Outcome): Boolean {
        if (st.credential?.rotationDeferred != true) return false
        val a = o.ack()
        if (a != Ack.ACKED && a != Ack.ALREADY_ACKED) return false
        if (!st.running || !st.isGuardian) return false
        val r = core.refresh(FoxRefreshRequest(renew = true))
        renewsSent++
        val rst = parse(r)
        rst?.let { last = it }
        net?.onRefreshResult(r.ok && rst?.ok == true, rst)
        log("renew after ack: ok=${r.ok} code=${if (r.ok) "-" else codeOf(r.error)}")
        return r.ok
    }

    private fun credentialFromVault(): FoxCredential {
        val c = vault.read() ?: throw NoCredential()
        return when (c.kind) {
            StoredCredential.Kind.REFRESH -> FoxCredential.Refresh(c.token)
            StoredCredential.Kind.SESSION -> FoxCredential.Session(c.token)
        }
    }

    private class NoCredential : Exception("no committed credential")

    /// Start the guardian session (see the class comment). Never throws.
    @Synchronized
    fun start(): Result {
        val l = core.ensureLoaded()
        if (!l.ok) return failed(l, null)
        if (!FoxBundledCore.guardianCapable(core.coreApi())) {
            return Result.Failed(FoxFailurePolicy.E_UNSUPPORTED, "guardian needs core_api >= ${FoxBundledCore.GUARDIAN_MIN_API}, loaded ${core.coreApi()}")
        }
        val pr = core.status()
        val pre = parse(pr) ?: return failed(pr, null)
        last = pre
        if (pre.running || pre.state == FoxCoreStatus.STATE_STARTING) return Result.Failed(FoxFailurePolicy.E_STATE, "session already ${pre.state}", pre)
        val ackCap = ackCapable(pre)
        // §9.8 step 3: an unacked token in this :fox (or, 2.0, any held token)
        // is made durable BEFORE we start with what the vault holds.
        val (o, _) = reconcile(pre)
        if (o.blocksStart(ackCap)) return rotationFailure(o, pre)
        val credential = try {
            credentialFromVault()
        } catch (_: NoCredential) {
            return Result.Failed(E_SIGN_IN, "no committed credential in the vault: sign in", pre, o)
        } catch (e: VaultException) {
            return Result.Failed(E_VAULT, "vault ${e.reason}${e.recovery?.let { " ($it)" } ?: ""}", pre, o)
        }
        val session = FoxSession.guardian(options(credential, ackCap))
        val r = core.start(session)
        val st = parse(r)
        if (st != null) last = st
        if (r.serviceDied || st == null) {
            net?.onStartResult(false, st)
            return failed(r, st) // a new :fox holds nothing we did not give it
        }
        val ok = r.ok && st.ok
        // M4.3 sync: DoH memory records the outcome; a successful START starts
        // the network follower on the start's underlay.
        net?.onStartResult(ok, st)
        sessionUp = ok
        // success: TAKE (exchange/rotation during START); failure: §9.3 FxA
        // outputs of a failed START are held too — reconcile what it says.
        val (o2, renewed) = reconcile(st, afterStart = ok)
        return if (ok) Result.Ok(st, o2, renewed) else failed(r, st, o2)
    }

    /// Status poll: rotation + renew-after-ACK. Never throws.
    @Synchronized
    fun tick(): Result {
        val r = core.status()
        val st = parse(r)
        noteStatus(st, r)
        if (st == null) return failed(r, null)
        last = st
        val (o, renewed) = reconcile(st)
        return when (o) {
            is Outcome.VaultFailed, is Outcome.TakeFailed -> rotationFailure(o, st)
            else -> Result.Ok(st, o, renewed)
        }
    }

    /// TAKE+persist, then STOP; after STOP the reply is reconciled again
    /// (§9.8 step 2). [force]: STOP even when a 2.0 core's rotation could
    /// not be persisted (it is then lost; a 2.1 core keeps it across STOP).
    @Synchronized
    fun stop(force: Boolean = false): Result {
        val sr = core.status()
        val st0 = parse(sr)
        val ackCap = ackCapable(st0)
        var pre: Outcome? = null
        if (st0 != null && core.coreApi() >= FoxBundledCore.GUARDIAN_MIN_API && st0.isGuardian) {
            pre = rotation.beforeStop(core.serviceInstance(), ackCap)
            note(pre)
            if (!FoxCredentialRotation.mayStop(pre, ackCap) && !force) return rotationFailure(pre, st0)
        }
        val r = core.stop()
        // STOP was sent: the session is over for us whatever the reply says
        // (FoxCoreClient released the guard before the IPC).
        endSession(byCore = false)
        val st = parse(r)
        if (st != null) last = st
        if (!r.ok || st == null) return failed(r, st, pre)
        val post = if (ackCap) reconcile(st).first else pre
        return Result.Ok(st, post)
    }

    /// Sign-out (§9.8 step 4): STOP → ACK{drop} of the core's newest token →
    /// vault wipe. The wipe runs whatever the core answers.
    @Synchronized
    fun signOut(): Result {
        val stopped = stop(force = true)
        val ackCap = ackCapable(last) && core.coreApi() >= FoxBundledCore.GUARDIAN_MIN_API
        val vs = runCatching { rotation.signOut(ackCap) }
        lastOutcome = null
        log("sign-out: stop=${if (stopped is Result.Failed) stopped.code else "ok"} drop=${if (ackCap) "sent" else "n/a"}")
        return when {
            vs.isFailure -> Result.Failed(E_VAULT, "wipe failed: ${vs.exceptionOrNull()?.javaClass?.simpleName}", last)
            vs.getOrNull() !is VaultState.Empty -> Result.Failed(E_VAULT, "wipe left ${vs.getOrNull()}", last)
            else -> Result.Ok(last)
        }
    }

    /// M4.3 sync (G-4): a settled change of the underlying network while our
    /// guardian session runs ([FoxNetworkFollower] → [FoxNetworkPolicy]).
    /// REFRESH: FoxRefresh{network_changed} (new upstream session, listener
    /// and TUN kept), recorded in the DoH memory, reconciled like any Status.
    /// RESTART: the new network needs a START-only field (dns_system_fallback)
    /// → stop (credential persisted first) + start with a fresh plan.
    /// WAIT/NONE: nothing. Never throws; null when there is no session.
    @Synchronized
    fun onNetworkChange(d: FoxNetDecision, next: FoxUnderlay): Result? {
        if (!sessionUp) return null
        return when (d.action) {
            FoxNetAction.NONE, FoxNetAction.WAIT -> Result.Ok(last)
            FoxNetAction.REFRESH -> {
                val r = core.refresh(FoxRefreshRequest(networkChanged = true))
                val st = parse(r)
                if (st != null) last = st
                net?.onRefreshResult(r.ok && st?.ok == true, st, next)
                log("network ${d.reason}: refresh ok=${r.ok && st?.ok == true}")
                noteStatus(st, r)
                when {
                    st == null -> failed(r, null)
                    !(r.ok && st.ok) -> failed(r, st)
                    else -> reconcile(st).let { (o, renewed) -> Result.Ok(last, o, renewed) }
                }
            }
            FoxNetAction.RESTART -> {
                log("network ${d.reason}: restart for a START-only DNS field")
                when (val s = stop()) {
                    is Result.Failed -> s
                    is Result.Ok -> start()
                }
            }
        }
    }

    /// What the UI may show: old (vault) and new (core) credential state, no token.
    fun credentialState(): FoxCredentialState {
        val st = last
        val c = st?.credential
        val vs = runCatching { vault.state() }.getOrNull()
        return FoxCredentialState(
            capabilityAck = st?.supportsCredentialAck == true,
            instance = st?.instance,
            held = c?.held,
            gen = c?.gen ?: st?.credentialSeq,
            ackedGen = c?.ackedGen,
            unacked = c?.unacked,
            rotationDeferred = c?.rotationDeferred,
            vaultGeneration = (vs as? VaultState.Ready)?.generation,
            vault = when (vs) {
                null -> "unknown"
                is VaultState.Ready -> "ready"
                is VaultState.Empty -> "empty"
                is VaultState.RecoveryRequired -> "recovery_required:${vs.reason}"
                VaultState.Unavailable -> "unavailable"
            },
            lastOutcome = lastOutcome?.toString() ?: "none",
        )
    }

    override fun toString() = "FoxGuardianEngine(${credentialState().toMap()})"
}
