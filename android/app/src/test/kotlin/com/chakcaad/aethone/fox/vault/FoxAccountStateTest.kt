package com.chakcaad.aethone.fox.vault

import com.chakcaad.aethone.fox.FoxCoreStatus
import com.chakcaad.aethone.fox.vault.FoxAccountEvent.FxaCheckResult.Outcome
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// M4 A1 — account state machine: allowed transitions, forbidden ones, and
/// E_AUTH as "needs-check" only.
class FoxAccountStateTest {
    private val U = FoxAccountState.Unauthenticated
    private val R = FoxAccountState.Resting.UNAUTHENTICATED

    private fun FoxAccountMachine.ok(e: FoxAccountEvent): FoxAccountTransition =
        apply(e).also { assertTrue("expected accepted: $e from ${it.from} (${it.rejection})", it.accepted) }

    private fun FoxAccountMachine.refused(e: FoxAccountEvent) {
        val before = state
        val t = apply(e)
        assertFalse("expected forbidden: $e from $before", t.accepted)
        assertEquals("state unchanged", before, state)
        assertTrue(t.rejection!!.isNotEmpty())
    }

    private fun authenticated(gen: Long = 1) = FoxAccountMachine(FoxAccountState.Authenticated(gen))

    private fun checkId(t: FoxAccountTransition) = (t.effects.single() as FoxAccountEffect.CheckWithFxa).checkId

    @Test
    fun happyPath_verifiedLogin() {
        val m = FoxAccountMachine()
        m.ok(FoxAccountEvent.LoginStarted)
        assertEquals(FoxAccountState.LoginInProgress(false, R), m.state)
        m.ok(FoxAccountEvent.SessionCaptured(verified = true))
        assertEquals(FoxAccountState.LoginInProgress(true, R), m.state)
        m.ok(FoxAccountEvent.CredentialStored(1))
        assertEquals(FoxAccountState.Authenticated(1), m.state)
        assertEquals("authenticated", m.state.wireName)
    }

    @Test
    fun unverifiedLogin_waitsForExplicitVerification() {
        val m = FoxAccountMachine()
        m.ok(FoxAccountEvent.LoginStarted)
        m.ok(FoxAccountEvent.SessionCaptured(verified = false))
        assertEquals(FoxAccountState.VerificationPending(R), m.state)
        m.refused(FoxAccountEvent.CredentialStored(1)) // never authenticated unverified
        m.ok(FoxAccountEvent.SessionCaptured(verified = false))
        assertEquals(FoxAccountState.VerificationPending(R), m.state)
        m.ok(FoxAccountEvent.SessionVerified)
        assertEquals(FoxAccountState.LoginInProgress(true, R), m.state)
        m.ok(FoxAccountEvent.CredentialStored(1))
        assertEquals(FoxAccountState.Authenticated(1), m.state)
    }

    @Test
    fun coreEAuth_isNeedsCheck_neverDirectVerdict() {
        val m = authenticated()
        val t = m.ok(FoxAccountSignals.fromCoreErrorCode("E_AUTH")!!)
        val id = checkId(t)
        assertEquals(FoxAccountState.Authenticated(1, pendingCheck = id), m.state)
        // repeated E_AUTH while a check is out: no second check
        assertTrue(m.ok(FoxAccountEvent.CoreAuthError).effects.isEmpty())
        // only the verified result moves it
        m.ok(FoxAccountEvent.FxaCheckResult(id, Outcome.REVOKED))
        assertEquals(FoxAccountState.Revoked, m.state)
    }

    @Test
    fun coreEAuth_duringExchange_isNeedsCheck_thenUnverifiedGoesToVerificationPending() {
        val m = FoxAccountMachine(FoxAccountState.LoginInProgress(true, R))
        val id = checkId(m.ok(FoxAccountEvent.CoreAuthError))
        assertEquals(FoxAccountState.LoginInProgress(true, R, id), m.state)
        m.refused(FoxAccountEvent.CredentialStored(1)) // check outstanding
        m.ok(FoxAccountEvent.FxaCheckResult(id, Outcome.SESSION_UNVERIFIED))
        assertEquals(FoxAccountState.VerificationPending(R), m.state)
    }

    @Test
    fun checkResults_valid_inconclusive_expired() {
        val m = authenticated()
        var id = checkId(m.ok(FoxAccountEvent.CoreAuthError))
        m.ok(FoxAccountEvent.FxaCheckResult(id, Outcome.VALID))
        assertEquals(FoxAccountState.Authenticated(1), m.state)
        id = checkId(m.ok(FoxAccountEvent.CoreAuthError))
        m.ok(FoxAccountEvent.FxaCheckResult(id, Outcome.INCONCLUSIVE))
        assertEquals(FoxAccountState.Authenticated(1), m.state)
        id = checkId(m.ok(FoxAccountEvent.CoreAuthError))
        m.refused(FoxAccountEvent.FxaCheckResult(id, Outcome.SESSION_UNVERIFIED))
        m.ok(FoxAccountEvent.FxaCheckResult(id, Outcome.EXPIRED))
        assertEquals(FoxAccountState.Expired, m.state)
    }

    @Test
    fun staleOrUnrequestedCheckResult_isRefused() {
        val m = authenticated()
        m.refused(FoxAccountEvent.FxaCheckResult(1, Outcome.REVOKED)) // nobody asked
        val id = checkId(m.ok(FoxAccountEvent.CoreAuthError))
        m.refused(FoxAccountEvent.FxaCheckResult(id + 1, Outcome.REVOKED))
        assertEquals(FoxAccountState.Authenticated(1, id), m.state)
    }

    @Test
    fun otherCoreCodes_neverTouchAccount() {
        for (c in listOf("E_QUOTA", "E_REGION", "E_UPSTREAM", "E_CONFIG", "E_STATE", "E_IPC", null)) assertNull(c, FoxAccountSignals.fromCoreErrorCode(c))
        assertEquals(FoxAccountEvent.CoreAuthError, FoxAccountSignals.fromStatus(FoxCoreStatus(ok = false, state = "stopped", errorCode = "E_AUTH")))
        assertEquals(
            FoxAccountEvent.CoreAuthError,
            FoxAccountSignals.fromStatus(FoxCoreStatus(ok = true, state = "running", lastError = FoxCoreStatus.ErrorInfo("E_AUTH", null, null, null))),
        )
        assertNull(FoxAccountSignals.fromStatus(FoxCoreStatus(ok = false, state = "stopped", errorCode = "E_QUOTA")))
    }

    @Test
    fun eAuth_inStatesWithNothingToCheck_isNoOp() {
        for (s in listOf(U, FoxAccountState.Expired, FoxAccountState.Revoked, FoxAccountState.VerificationPending(R),
            FoxAccountState.LoginInProgress(false, R), FoxAccountState.RecoveryRequired(RecoveryReason.CORRUPT))) {
            val m = FoxAccountMachine(s)
            val t = m.ok(FoxAccountEvent.CoreAuthError)
            assertEquals(s, m.state)
            assertTrue(t.effects.isEmpty())
        }
    }

    @Test
    fun reauth_fromExpiredOrRevoked_cancelReturnsThere() {
        for (s in listOf(FoxAccountState.Expired, FoxAccountState.Revoked)) {
            val m = FoxAccountMachine(s)
            m.ok(FoxAccountEvent.LoginStarted)
            m.ok(FoxAccountEvent.SessionCaptured(false))
            m.ok(FoxAccountEvent.LoginCancelled)
            assertEquals(s, m.state)
            m.ok(FoxAccountEvent.LoginStarted)
            m.ok(FoxAccountEvent.SessionCaptured(true))
            m.ok(FoxAccountEvent.CredentialStored(5))
            assertEquals(FoxAccountState.Authenticated(5), m.state)
        }
    }

    @Test
    fun exchangeFailure_backToBrowsing_notAuthenticated() {
        val m = FoxAccountMachine(FoxAccountState.LoginInProgress(true, R))
        m.ok(FoxAccountEvent.ExchangeFailed)
        assertEquals(FoxAccountState.LoginInProgress(false, R), m.state)
        m.refused(FoxAccountEvent.CredentialStored(1))
        m.refused(FoxAccountEvent.ExchangeFailed)
    }

    @Test
    fun rotation_onlyForward() {
        val m = authenticated(3)
        m.ok(FoxAccountEvent.CredentialStored(4))
        m.refused(FoxAccountEvent.CredentialStored(4))
        m.refused(FoxAccountEvent.CredentialStored(2))
        assertEquals(FoxAccountState.Authenticated(4), m.state)
    }

    @Test
    fun restoreFromVault() {
        var m = FoxAccountMachine()
        m.ok(FoxAccountEvent.RestoredFromVault(VaultState.Ready(7, StoredCredential.Kind.REFRESH, 1, 2)))
        assertEquals(FoxAccountState.Authenticated(7), m.state)
        m.refused(FoxAccountEvent.RestoredFromVault(VaultState.Empty(0))) // only at startup
        m = FoxAccountMachine()
        m.ok(FoxAccountEvent.RestoredFromVault(VaultState.RecoveryRequired(RecoveryReason.KEY_MISSING)))
        assertEquals(FoxAccountState.RecoveryRequired(RecoveryReason.KEY_MISSING), m.state)
        m = FoxAccountMachine()
        m.ok(FoxAccountEvent.RestoredFromVault(VaultState.Unavailable))
        assertEquals(U, m.state)
        m.ok(FoxAccountEvent.RestoredFromVault(VaultState.Ready(1, StoredCredential.Kind.SESSION, -1, 0)))
        assertEquals("a parked session token is not an account", U, m.state)
    }

    @Test
    fun recoveryRequired_fromAnywhere_leftOnlyByAcknowledgement() {
        val states = listOf(U, FoxAccountState.LoginInProgress(true, R), FoxAccountState.VerificationPending(R),
            FoxAccountState.Authenticated(2), FoxAccountState.Expired, FoxAccountState.Revoked)
        for (s in states) {
            val m = FoxAccountMachine(s)
            m.ok(FoxAccountEvent.VaultRecovery(RecoveryReason.AUTHENTICATION_FAILED))
            assertEquals("recovery_required", m.state.wireName)
            for (e in listOf(FoxAccountEvent.LoginStarted, FoxAccountEvent.SignedOut, FoxAccountEvent.CredentialStored(9),
                FoxAccountEvent.SessionVerified, FoxAccountEvent.SessionCaptured(true), FoxAccountEvent.FxaCheckResult(1, Outcome.VALID),
                FoxAccountEvent.RestoredFromVault(VaultState.Empty(0)))) m.refused(e)
            m.ok(FoxAccountEvent.RecoveryAcknowledged)
            assertEquals(U, m.state)
        }
    }

    @Test
    fun forbiddenTransitions() {
        authenticated().refused(FoxAccountEvent.LoginStarted)
        authenticated().refused(FoxAccountEvent.RecoveryAcknowledged)
        authenticated().refused(FoxAccountEvent.SessionVerified)
        FoxAccountMachine().refused(FoxAccountEvent.CredentialStored(1))
        FoxAccountMachine().refused(FoxAccountEvent.SessionCaptured(true))
        FoxAccountMachine().refused(FoxAccountEvent.SessionVerified)
        FoxAccountMachine().refused(FoxAccountEvent.LoginCancelled)
        FoxAccountMachine().refused(FoxAccountEvent.RecoveryAcknowledged)
        FoxAccountMachine(FoxAccountState.LoginInProgress(false, R)).refused(FoxAccountEvent.LoginStarted)
        FoxAccountMachine(FoxAccountState.LoginInProgress(false, R)).refused(FoxAccountEvent.CredentialStored(1))
        FoxAccountMachine(FoxAccountState.VerificationPending(R)).refused(FoxAccountEvent.ExchangeFailed)
        FoxAccountMachine(FoxAccountState.Expired).refused(FoxAccountEvent.CredentialStored(1))
        FoxAccountMachine(FoxAccountState.Revoked).refused(FoxAccountEvent.SessionVerified)
        FoxAccountMachine(FoxAccountState.Expired).refused(FoxAccountEvent.FxaCheckResult(1, Outcome.VALID))
    }

    @Test
    fun signOut_fromEveryNonRecoveryState() {
        for (s in listOf(U, FoxAccountState.LoginInProgress(true, R), FoxAccountState.VerificationPending(R),
            FoxAccountState.Authenticated(2, 5), FoxAccountState.Expired, FoxAccountState.Revoked)) {
            val m = FoxAccountMachine(s)
            m.ok(FoxAccountEvent.SignedOut)
            assertEquals(U, m.state)
        }
    }

    @Test
    fun wireNames_areTheSevenStates() {
        val names = listOf(U, FoxAccountState.LoginInProgress(false, R), FoxAccountState.VerificationPending(R), FoxAccountState.Authenticated(1),
            FoxAccountState.Expired, FoxAccountState.Revoked, FoxAccountState.RecoveryRequired(RecoveryReason.CORRUPT)).map { it.wireName }
        assertEquals(
            listOf("unauthenticated", "login_in_progress", "verification_pending", "authenticated", "expired", "revoked", "recovery_required"),
            names,
        )
    }
}
