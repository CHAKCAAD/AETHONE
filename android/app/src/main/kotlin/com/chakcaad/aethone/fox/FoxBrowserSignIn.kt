package com.chakcaad.aethone.fox

import com.chakcaad.aethone.fox.vault.FoxAccountEvent

// M4.6 — AETHONE browser sign-in, attempt lifecycle (pure Kotlin).
//
// Provenance: independent AETHONE design (docs/M4.6-AUTH-ARCHITECTURE.md §5);
// behaviour informed by the Arman VPN client (GPL-3.0, read only, nothing
// copied). The core side is CORE-API-2 rev. 2.2 FoxExchangeSession (fox-core
// branch m4.6-session-exchange, unreleased): this class only decides WHEN to
// ask it and what each answer means; the credential then follows the unchanged
// §9 TAKE → vault commit → ACK path (FoxCredentialRotation).
//
// Rules it enforces (each one a test in FoxBrowserSignInTest):
//  * one attempt at a time; a new attempt supersedes (cancels) the old one;
//  * every callback carries its attempt id; callbacks of an ended or other
//    attempt are refused (stale page messages, late core replies, duplicates);
//  * the WebView lifecycle is independent of the VPN: nothing here starts,
//    stops or reads a Fox session; an exchange is refused by the core while a
//    session runs (E_STATE busy) and that is surfaced, never worked around;
//  * a captured session is only a session: the account becomes authenticated
//    only after the vault committed the exchanged refresh token;
//  * "not confirmed yet" keeps the page open (the person still has to type a
//    code there) and is retried; "invalid" ends the attempt unless a newer
//    session from the same page already replaced it;
//  * a hard deadline (15 min, like FxA's own sign-in windows) ends everything.
//
// NOT WIRED (no Activity/WebView/channel uses it yet); Fox stays OFF.

/// What the core's FoxExchangeSession answered, already classified.
sealed class FoxExchangeOutcome {
    data class Exchanged(val instance: String, val gen: Long) : FoxExchangeOutcome()
    object Unverified : FoxExchangeOutcome()
    object Invalid : FoxExchangeOutcome()
    object Cancelled : FoxExchangeOutcome()
    object Busy : FoxExchangeOutcome()
    data class Failed(val code: String) : FoxExchangeOutcome()

    companion object {
        /// Maps an exchange reply's error_code/detail (CORE-API-2 §10.5).
        fun classify(ok: Boolean, instance: String?, gen: Long, code: String?, detail: String?): FoxExchangeOutcome = when {
            ok && instance != null && gen > 0 -> Exchanged(instance, gen)
            detail == "session_unverified" -> Unverified
            detail == "session_invalid" -> Invalid
            detail == "cancelled" -> Cancelled
            detail == "busy" -> Busy
            else -> Failed(code ?: "E_UNKNOWN")
        }
    }
}

class FoxBrowserSignIn(private val clock: () -> Long = System::currentTimeMillis) {
    enum class Phase { PAGE, CONFIRMING, EXCHANGED, DONE, CANCELLED, FAILED, TIMED_OUT }

    companion object {
        const val DEADLINE_MS = 15 * 60 * 1000L
        /// Per exchange call: short, so a page close can cancel quickly and
        /// the UI stays responsive; the attempt retries while the page is open.
        const val EXCHANGE_WAIT_MS = 30_000
    }

    /// One attempt. Mutated only under the registry's lock.
    class Attempt internal constructor(val id: Long, val startedAt: Long, expectedEmail: String?) {
        val gate = FoxWebChannelGate(id, expectedEmail)
        var phase: Phase = Phase.PAGE
            internal set
        internal var session: FoxCapturedSession? = null
        internal var exchangeInFlight = false
        var failure: String? = null
            internal set
        var exchanged: FoxExchangeOutcome.Exchanged? = null
            internal set
        val ended get() = phase == Phase.DONE || phase == Phase.CANCELLED || phase == Phase.FAILED || phase == Phase.TIMED_OUT
        override fun toString() = "Attempt(id=$id, phase=$phase, session=${session != null})"
    }

    /// Result of a call: accepted or not, and the account-machine events to apply.
    data class Step(val accepted: Boolean, val events: List<FoxAccountEvent> = emptyList(), val why: String? = null,
                    /// true when the caller must call FoxStop to cancel an exchange in flight.
                    val cancelCoreExchange: Boolean = false)

    private var nextId = 1L
    private var current: Attempt? = null

    @Synchronized
    fun current(): Attempt? = current

    /// Opens a new attempt (the page is about to load). A live previous
    /// attempt is cancelled first (its page/gate is dead from here on).
    @Synchronized
    fun begin(expectedEmail: String? = null): Pair<Attempt, Step> {
        val prev = current
        var cancelCore = false
        val events = mutableListOf<FoxAccountEvent>()
        if (prev != null && !prev.ended) {
            cancelCore = prev.exchangeInFlight
            end(prev, Phase.CANCELLED, "superseded")
            events += FoxAccountEvent.LoginCancelled
        }
        val a = Attempt(nextId++, clock(), expectedEmail)
        current = a
        events += FoxAccountEvent.LoginStarted
        return a to Step(true, events, cancelCoreExchange = cancelCore)
    }

    private fun live(id: Long): Attempt? {
        val a = current ?: return null
        if (a.id != id || a.ended) return null
        if (clock() - a.startedAt > DEADLINE_MS) {
            end(a, Phase.TIMED_OUT, "deadline")
            return null
        }
        return a
    }

    private fun end(a: Attempt, phase: Phase, why: String?) {
        a.phase = phase
        if (phase != Phase.DONE) a.failure = why
        a.session = null
        a.gate.close()
    }

    /// A message the WebView delivered for attempt [id]. Returns the gate
    /// result (a Reply is posted back to the page by the caller) and the step.
    @Synchronized
    fun onPageMessage(id: Long, origin: String?, isMainFrame: Boolean, raw: String?): Pair<FoxWebChannelGate.Result, Step> {
        val a = live(id) ?: return FoxWebChannelGate.Result.Rejected("stale_attempt") to Step(false, why = "stale_attempt")
        val r = a.gate.handle(origin, isMainFrame, raw)
        if (r !is FoxWebChannelGate.Result.Captured) return r to Step(r !is FoxWebChannelGate.Result.Rejected, why = (r as? FoxWebChannelGate.Result.Rejected)?.reason)
        if (a.phase != Phase.PAGE && a.phase != Phase.CONFIRMING) return r to Step(false, why = "late_session")
        a.session = r.session
        a.phase = Phase.CONFIRMING
        return r to Step(true, listOf(FoxAccountEvent.SessionCaptured(r.session.verified)))
    }

    /// The session token to exchange now, or null (nothing captured, call
    /// already in flight, attempt over). Marks the call in flight.
    @Synchronized
    fun takeExchangeJob(id: Long): Pair<String, Int>? {
        val a = live(id) ?: return null
        if (a.phase != Phase.CONFIRMING || a.exchangeInFlight) return null
        val s = a.session ?: return null
        a.exchangeInFlight = true
        return s.sessionToken to EXCHANGE_WAIT_MS
    }

    /// The core answered the exchange of [sessionToken] for attempt [id].
    @Synchronized
    fun onExchangeResult(id: Long, sessionToken: String, outcome: FoxExchangeOutcome): Step {
        val a = current
        if (a == null || a.id != id) return Step(false, why = "stale_attempt")
        a.exchangeInFlight = false
        if (a.ended) return Step(false, why = "attempt_ended")
        if (live(id) == null) return Step(false, listOf(FoxAccountEvent.LoginCancelled), why = "deadline")
        val newer = a.session?.sessionToken != sessionToken // the page signed in again meanwhile
        return when (outcome) {
            is FoxExchangeOutcome.Exchanged -> {
                if (newer) return Step(false, why = "superseded_session") // the held token belongs to an older session: TAKE/ACK still persists it safely; do not finish on it
                a.exchanged = outcome
                a.phase = Phase.EXCHANGED
                Step(true, listOf(FoxAccountEvent.SessionVerified))
            }
            FoxExchangeOutcome.Unverified, FoxExchangeOutcome.Cancelled -> Step(true, why = "retry") // page stays open
            FoxExchangeOutcome.Invalid -> if (newer) Step(true, why = "retry_newer") else {
                end(a, Phase.FAILED, "session_invalid"); Step(true, listOf(FoxAccountEvent.LoginCancelled), why = "session_invalid")
            }
            FoxExchangeOutcome.Busy -> { end(a, Phase.FAILED, "fox_running"); Step(true, listOf(FoxAccountEvent.LoginCancelled), why = "fox_running") }
            is FoxExchangeOutcome.Failed -> Step(true, why = "retry_" + outcome.code) // transient (network, 5xx): retry while the page is open
        }
    }

    /// The vault committed the exchanged token (FoxCredentialRotation
    /// returned Persisted/Confirmed with [generation]). Ends the attempt.
    @Synchronized
    fun onCommitted(id: Long, generation: Long): Step {
        val a = current
        if (a == null || a.id != id || a.phase != Phase.EXCHANGED) return Step(false, why = "not_exchanged")
        end(a, Phase.DONE, null)
        return Step(true, listOf(FoxAccountEvent.CredentialStored(generation)))
    }

    /// The person closed the page (back, close button, Activity destroyed).
    @Synchronized
    fun cancel(id: Long): Step {
        val a = current
        if (a == null || a.id != id || a.ended) return Step(false, why = "stale_attempt")
        if (a.phase == Phase.EXCHANGED) return Step(false, why = "commit_pending") // the token is held by the core: finish TAKE/commit/ACK first
        val cancelCore = a.exchangeInFlight
        end(a, Phase.CANCELLED, "closed")
        return Step(true, listOf(FoxAccountEvent.LoginCancelled), cancelCoreExchange = cancelCore)
    }

    // ---- M4.6.1 (FoxSignInController) ----

    /// The page-reported email of the session currently held for attempt
    /// [id] (display/binding input only — FxA's own answer decides).
    @Synchronized
    fun capturedEmail(id: Long): String? = current?.takeIf { it.id == id && !it.ended }?.session?.email

    /// The core lost the exchanged token before the vault commit (`:fox`
    /// died: TAKE E_STATE / binding mismatch). Two-phase sign-in: the session
    /// is still alive at FxA, so go back to CONFIRMING and exchange it again.
    @Synchronized
    fun onCoreLost(id: Long): Step {
        val a = current
        if (a == null || a.id != id || a.phase != Phase.EXCHANGED) return Step(false, why = "not_exchanged")
        if (live(id) == null) return Step(false, listOf(FoxAccountEvent.LoginCancelled), why = "deadline")
        a.exchanged = null
        a.phase = Phase.CONFIRMING
        return Step(true, why = "re_exchange")
    }

    /// Ends attempt [id] as FAILED for a reason the controller decided
    /// (account mismatch, repeated transient failures, unusable core, a
    /// vault failure the person gave up on). Also ends an EXCHANGED attempt:
    /// the caller then drops the core's copy (ACK drop) and ends the session.
    @Synchronized
    fun fail(id: Long, why: String): Step {
        val a = current
        if (a == null || a.id != id || a.ended) return Step(false, why = "stale_attempt")
        val cancelCore = a.exchangeInFlight
        end(a, Phase.FAILED, why)
        return Step(true, listOf(FoxAccountEvent.LoginCancelled), why = why, cancelCoreExchange = cancelCore)
    }

    /// Is [token] still the session the page last reported for attempt [id]?
    /// (false = the page signed in again meanwhile, or the attempt ended).
    @Synchronized
    fun isCurrentSession(id: Long, token: String): Boolean =
        current?.takeIf { it.id == id && !it.ended }?.session?.sessionToken == token

    /// The session token of an EXCHANGED attempt (commit retry / abandon
    /// only). Never logged by callers.
    @Synchronized
    fun takeSessionForCommit(id: Long): String? =
        current?.takeIf { it.id == id && !it.ended && it.phase == Phase.EXCHANGED }?.session?.sessionToken

    /// Periodic check (UI tick): ends an attempt past its deadline.
    @Synchronized
    fun tick(): Step {
        val a = current ?: return Step(false)
        if (a.ended || clock() - a.startedAt <= DEADLINE_MS || a.phase == Phase.EXCHANGED) return Step(false)
        val cancelCore = a.exchangeInFlight
        end(a, Phase.TIMED_OUT, "deadline")
        return Step(true, listOf(FoxAccountEvent.LoginCancelled), cancelCoreExchange = cancelCore)
    }
}
