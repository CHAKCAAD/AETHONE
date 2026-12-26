package com.chakcaad.aethone.fox.vault

import com.chakcaad.aethone.fox.FoxCoreStatus
import com.chakcaad.aethone.fox.FoxFailurePolicy

/// M4 A1 — Fox account state machine (pure, JVM-testable).
///
/// Rule: states change ONLY on explicit signals — sign-in flow events from
/// the WebView/exchange, a verified FxA check result, vault results, or the
/// user. A core error is never an account verdict by itself: E_AUTH becomes
/// [FoxAccountEvent.CoreAuthError] = "needs-check", which records an
/// outstanding check and emits [FoxAccountEffect.CheckWithFxa]; only the
/// matching [FoxAccountEvent.FxaCheckResult] may move the account to
/// expired / revoked / verification_pending. Other core codes (E_QUOTA,
/// E_REGION, E_UPSTREAM, E_CONFIG, E_STATE, …) never touch account state.
///
/// Holds no token and no email; toString is safe to log.
sealed class FoxAccountState(val wireName: String) {
    /// Where an abandoned login returns to.
    enum class Resting { UNAUTHENTICATED, EXPIRED, REVOKED }

    object Unauthenticated : FoxAccountState("unauthenticated") {
        override fun toString() = wireName
    }

    /// Sign-in page open ([exchanging]=false) or the verified session token
    /// is being exchanged by the core ([exchanging]=true). [pendingCheck] =
    /// id of an outstanding needs-check (E_AUTH during the exchange).
    data class LoginInProgress(val exchanging: Boolean, val returnTo: Resting, val pendingCheck: Long? = null) : FoxAccountState("login_in_progress")

    /// Session captured but FxA says / the page says it is not verified yet
    /// (email code, TOTP). Waits for an explicit verified signal.
    data class VerificationPending(val returnTo: Resting) : FoxAccountState("verification_pending")

    /// Vault holds a refresh token at [generation] (vault generation, not core seq).
    data class Authenticated(val generation: Long, val pendingCheck: Long? = null) : FoxAccountState("authenticated")

    /// A verified FxA check said the credential is no longer valid (expired / invalid grant).
    object Expired : FoxAccountState("expired") {
        override fun toString() = wireName
    }

    /// A verified FxA check said access was revoked (or the account is not entitled).
    object Revoked : FoxAccountState("revoked") {
        override fun toString() = wireName
    }

    /// The vault cannot be trusted/decrypted. Left only by an explicit,
    /// user-confirmed wipe ([FoxAccountEvent.RecoveryAcknowledged]).
    data class RecoveryRequired(val reason: RecoveryReason) : FoxAccountState("recovery_required")
}

sealed class FoxAccountEvent {
    /// Startup: the vault finished recovery. Only from unauthenticated.
    data class RestoredFromVault(val vault: VaultState) : FoxAccountEvent()

    object LoginStarted : FoxAccountEvent()
    object LoginCancelled : FoxAccountEvent()

    /// fxaccounts:login from the trusted page; [verified] as the page reported it.
    data class SessionCaptured(val verified: Boolean) : FoxAccountEvent()

    /// Explicit verified signal for a captured session (page re-sent login
    /// with verified=true, or a future core session check said verified).
    object SessionVerified : FoxAccountEvent()

    /// Exchange failed for a non-auth reason (network, quota without token…).
    object ExchangeFailed : FoxAccountEvent()

    /// The vault durably committed a refresh token at [generation].
    data class CredentialStored(val generation: Long) : FoxAccountEvent()

    /// E_AUTH from START/REFRESH/STATUS. Means "needs-check", nothing more.
    object CoreAuthError : FoxAccountEvent()

    /// Result of the FxA check the machine asked for (correlated by [checkId]).
    data class FxaCheckResult(val checkId: Long, val outcome: Outcome) : FoxAccountEvent() {
        enum class Outcome { VALID, SESSION_UNVERIFIED, EXPIRED, REVOKED, INCONCLUSIVE }
    }

    data class VaultRecovery(val reason: RecoveryReason) : FoxAccountEvent()

    /// The user confirmed recovery and the vault was wiped.
    object RecoveryAcknowledged : FoxAccountEvent()

    /// User signed out (vault wiped by the caller).
    object SignedOut : FoxAccountEvent()

    override fun toString(): String = javaClass.simpleName
}

sealed class FoxAccountEffect {
    /// Ask FxA (through the core / a future check op) whether the credential is still good.
    data class CheckWithFxa(val checkId: Long) : FoxAccountEffect()
}

/// Outcome of one event. [accepted]=false ⇒ forbidden; state unchanged.
data class FoxAccountTransition(
    val accepted: Boolean,
    val from: FoxAccountState,
    val to: FoxAccountState,
    val effects: List<FoxAccountEffect> = emptyList(),
    val rejection: String? = null,
)

/// Maps core replies to account events. Only E_AUTH maps; to needs-check.
object FoxAccountSignals {
    fun fromCoreErrorCode(code: String?): FoxAccountEvent? = if (code == FoxFailurePolicy.E_AUTH) FoxAccountEvent.CoreAuthError else null

    fun fromStatus(status: FoxCoreStatus): FoxAccountEvent? =
        fromCoreErrorCode(status.errorCode ?: if (!status.ok || status.running) status.lastError?.code else null)
}

/// Thread-safe holder of the current state.
class FoxAccountMachine(initial: FoxAccountState = FoxAccountState.Unauthenticated) {
    private var current: FoxAccountState = initial
    private var nextCheckId = 1L

    val state: FoxAccountState @Synchronized get() = current

    @Synchronized
    fun apply(event: FoxAccountEvent): FoxAccountTransition {
        val t = transition(current, event)
        if (t.accepted) current = t.to
        return t
    }

    private fun ok(from: FoxAccountState, to: FoxAccountState, vararg effects: FoxAccountEffect) =
        FoxAccountTransition(true, from, to, effects.toList())

    private fun no(from: FoxAccountState, event: FoxAccountEvent, why: String = "forbidden") =
        FoxAccountTransition(false, from, from, rejection = "$why: ${from.wireName} + $event")

    private fun resting(r: FoxAccountState.Resting): FoxAccountState = when (r) {
        FoxAccountState.Resting.UNAUTHENTICATED -> FoxAccountState.Unauthenticated
        FoxAccountState.Resting.EXPIRED -> FoxAccountState.Expired
        FoxAccountState.Resting.REVOKED -> FoxAccountState.Revoked
    }

    private fun transition(s: FoxAccountState, e: FoxAccountEvent): FoxAccountTransition {
        // Vault failure wins from anywhere.
        if (e is FoxAccountEvent.VaultRecovery) return ok(s, FoxAccountState.RecoveryRequired(e.reason))
        return when (s) {
            is FoxAccountState.Unauthenticated -> when (e) {
                is FoxAccountEvent.RestoredFromVault -> when (val v = e.vault) {
                    is VaultState.Ready -> if (v.kind == StoredCredential.Kind.REFRESH) ok(s, FoxAccountState.Authenticated(v.generation))
                    else ok(s, s) // a parked session token is not an account yet (exchange later, A4)
                    is VaultState.Empty -> ok(s, s)
                    is VaultState.RecoveryRequired -> ok(s, FoxAccountState.RecoveryRequired(v.reason))
                    VaultState.Unavailable -> ok(s, s) // undecided; caller retries reload
                }
                FoxAccountEvent.LoginStarted -> ok(s, FoxAccountState.LoginInProgress(false, FoxAccountState.Resting.UNAUTHENTICATED))
                FoxAccountEvent.SignedOut -> ok(s, s)
                FoxAccountEvent.CoreAuthError -> ok(s, s) // nothing to check
                else -> no(s, e)
            }
            is FoxAccountState.LoginInProgress -> when (e) {
                FoxAccountEvent.LoginCancelled -> ok(s, resting(s.returnTo))
                FoxAccountEvent.SignedOut -> ok(s, FoxAccountState.Unauthenticated)
                is FoxAccountEvent.SessionCaptured ->
                    if (e.verified) ok(s, s.copy(exchanging = true)) else ok(s, FoxAccountState.VerificationPending(s.returnTo))
                FoxAccountEvent.SessionVerified -> ok(s, s.copy(exchanging = true))
                FoxAccountEvent.ExchangeFailed -> if (s.exchanging) ok(s, s.copy(exchanging = false, pendingCheck = null)) else no(s, e)
                is FoxAccountEvent.CredentialStored ->
                    if (s.exchanging && s.pendingCheck == null) ok(s, FoxAccountState.Authenticated(e.generation))
                    else no(s, e, if (s.exchanging) "check outstanding" else "no verified session")
                FoxAccountEvent.CoreAuthError -> when {
                    !s.exchanging -> ok(s, s) // no exchange in flight: nothing to check
                    s.pendingCheck != null -> ok(s, s) // already asked
                    else -> nextCheckId++.let { id -> ok(s, s.copy(pendingCheck = id), FoxAccountEffect.CheckWithFxa(id)) }
                }
                is FoxAccountEvent.FxaCheckResult -> {
                    if (s.pendingCheck != e.checkId) return no(s, e, "stale check")
                    when (e.outcome) {
                        FoxAccountEvent.FxaCheckResult.Outcome.VALID -> ok(s, s.copy(pendingCheck = null))
                        FoxAccountEvent.FxaCheckResult.Outcome.INCONCLUSIVE -> ok(s, s.copy(exchanging = false, pendingCheck = null))
                        FoxAccountEvent.FxaCheckResult.Outcome.SESSION_UNVERIFIED -> ok(s, FoxAccountState.VerificationPending(s.returnTo))
                        FoxAccountEvent.FxaCheckResult.Outcome.EXPIRED -> ok(s, FoxAccountState.Expired)
                        FoxAccountEvent.FxaCheckResult.Outcome.REVOKED -> ok(s, FoxAccountState.Revoked)
                    }
                }
                else -> no(s, e)
            }
            is FoxAccountState.VerificationPending -> when (e) {
                FoxAccountEvent.LoginCancelled -> ok(s, resting(s.returnTo))
                FoxAccountEvent.SignedOut -> ok(s, FoxAccountState.Unauthenticated)
                is FoxAccountEvent.SessionCaptured ->
                    if (e.verified) ok(s, FoxAccountState.LoginInProgress(true, s.returnTo)) else ok(s, s)
                FoxAccountEvent.SessionVerified -> ok(s, FoxAccountState.LoginInProgress(true, s.returnTo))
                FoxAccountEvent.CoreAuthError -> ok(s, s) // nothing exchanged yet
                else -> no(s, e) // notably CredentialStored: never authenticated unverified
            }
            is FoxAccountState.Authenticated -> when (e) {
                is FoxAccountEvent.CredentialStored ->
                    if (e.generation > s.generation) ok(s, s.copy(generation = e.generation)) else no(s, e, "generation not newer")
                FoxAccountEvent.CoreAuthError ->
                    if (s.pendingCheck != null) ok(s, s)
                    else nextCheckId++.let { id -> ok(s, s.copy(pendingCheck = id), FoxAccountEffect.CheckWithFxa(id)) }
                is FoxAccountEvent.FxaCheckResult -> {
                    if (s.pendingCheck != e.checkId) return no(s, e, "stale check")
                    when (e.outcome) {
                        FoxAccountEvent.FxaCheckResult.Outcome.VALID, FoxAccountEvent.FxaCheckResult.Outcome.INCONCLUSIVE -> ok(s, s.copy(pendingCheck = null))
                        FoxAccountEvent.FxaCheckResult.Outcome.EXPIRED -> ok(s, FoxAccountState.Expired)
                        FoxAccountEvent.FxaCheckResult.Outcome.REVOKED -> ok(s, FoxAccountState.Revoked)
                        // a stored refresh token cannot be "unverified": refuse to guess
                        FoxAccountEvent.FxaCheckResult.Outcome.SESSION_UNVERIFIED -> no(s, e, "unverified is not a refresh-token verdict")
                    }
                }
                FoxAccountEvent.SignedOut -> ok(s, FoxAccountState.Unauthenticated)
                else -> no(s, e) // LoginStarted while authenticated: sign out first
            }
            FoxAccountState.Expired, FoxAccountState.Revoked -> {
                val r = if (s === FoxAccountState.Expired) FoxAccountState.Resting.EXPIRED else FoxAccountState.Resting.REVOKED
                when (e) {
                    FoxAccountEvent.LoginStarted -> ok(s, FoxAccountState.LoginInProgress(false, r))
                    FoxAccountEvent.SignedOut -> ok(s, FoxAccountState.Unauthenticated)
                    FoxAccountEvent.CoreAuthError -> ok(s, s)
                    else -> no(s, e)
                }
            }
            is FoxAccountState.RecoveryRequired -> when (e) {
                FoxAccountEvent.RecoveryAcknowledged -> ok(s, FoxAccountState.Unauthenticated)
                FoxAccountEvent.CoreAuthError -> ok(s, s)
                else -> no(s, e, "recovery required")
            }
        }
    }

    override fun toString() = "FoxAccountMachine(state=${state.wireName})"
}
