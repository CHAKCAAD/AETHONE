package com.chakcaad.aethone.fox

import com.chakcaad.aethone.fox.vault.FoxAccountEvent
import com.chakcaad.aethone.fox.vault.FoxAccountMachine
import com.chakcaad.aethone.fox.vault.FoxAccountState
import com.chakcaad.aethone.fox.vault.FoxCredentialPort
import com.chakcaad.aethone.fox.vault.FoxCredentialRotation
import com.chakcaad.aethone.fox.vault.FoxVault
import com.chakcaad.aethone.fox.vault.VaultState
import com.chakcaad.aethone.shield.MiniJson
import java.io.File
import java.io.FileOutputStream
import java.io.IOException

// M4.6.1 — the ONE owner of an AETHONE Fox browser sign-in (pure Kotlin,
// JVM-tested by FoxSignInControllerTest against a scripted mock core).
// AETHONE-original design (AGPL-3.0); nothing copied from Arman.
//
//   FoxSignInActivity (native WebView, debug source set only)
//     └─ page message (origin + isMainFrame from WebViewCompat's
//        WebMessageListener, never from the page)  → onPageMessage
//   FoxSignInController (main process; this file)
//     ├─ FoxBrowserSignIn + FoxWebChannelGate (attempt ids, gate)
//     ├─ FoxSignInCore.exchangeSession  (rev 2.2/2.3: wait_ms 0, destroy_session false)
//     ├─ binding: FxA's account_email (core) vs the page's email / expected email
//     ├─ FoxCredentialRotation over a BindingPort: TAKE must name the exchange's
//     │  (instance, gen) → vault beginRotation/commit → ACK          (§9 unchanged)
//     ├─ FoxAccountMachine: Authenticated ONLY after CredentialStored(vault gen)
//     ├─ FoxSignInCore.endSession  (rev 2.3 draft phase 2, after the commit)
//     └─ FoxSignInMarker (no secret) → restart restoration
//
// Ownership: this class owns state, cancel, timeout, retry and restoration.
// The Activity only renders [FoxSignInUi] and forwards page messages; Dart
// only sees [FoxSignInUi.toChannelMap] (no token, a masked email at most).
// The session token lives in FoxCapturedSession (redacted toString) inside
// FoxBrowserSignIn and in local variables of one job — never logged, never
// in the marker, never in a reply to Dart.

/// What the UI (Activity / Dart) may know. No secret; email masked.
data class FoxSignInUi(
    val attempt: Long,
    val state: String,
    val reason: String? = null,
    /// The person may retry the failed step without a new page visit.
    val retryable: Boolean = false,
    /// m***@example.com — FxA's own account email, masked; null before it is known.
    val accountHint: String? = null,
    /// The FxA session could not be ended (stays in the account's connected
    /// services until it expires). Honest residual, shown in diagnostics.
    val sessionLeftOpen: Boolean = false,
) {
    val terminal: Boolean get() = state in TERMINAL

    fun toChannelMap(): Map<String, Any?> = linkedMapOf(
        "attempt" to attempt, "state" to state, "reason" to reason, "retryable" to retryable,
        "accountHint" to accountHint, "sessionLeftOpen" to sessionLeftOpen,
    )

    companion object {
        const val IDLE = "idle"
        const val REFUSED = "refused" // never started (policy, core, account state)
        const val PAGE = "page"
        const val VERIFICATION_PENDING = "verification_pending"
        const val CONFIRMING = "confirming"
        const val FINISHING = "finishing" // exchanged; vault commit / ACK in progress
        const val DONE = "done" // vault committed: account authenticated (NOT "connected")
        const val CANCELLED = "cancelled"
        const val FAILED = "failed"
        const val TIMED_OUT = "timed_out"
        const val INTERRUPTED = "interrupted" // app restarted mid-attempt; sign in again
        val TERMINAL = setOf(IDLE, REFUSED, DONE, CANCELLED, FAILED, TIMED_OUT, INTERRUPTED)

        fun mask(email: String?): String? {
            if (email == null) return null
            val at = email.lastIndexOf('@')
            if (at < 1) return null
            return email.first() + "***" + email.substring(at)
        }
    }
}

/// Runs controller jobs off the UI thread. Production: one single-thread
/// scheduled executor. Tests: a virtual-time queue.
fun interface FoxSignInScheduler {
    fun schedule(delayMs: Long, task: () -> Unit)
}

/// Non-secret, crash-safe progress marker (app-private, no-backup dir) for
/// restart restoration. Holds attempt id, phase and, once exchanged, the
/// core's (instance, gen) — never a token, never an email.
class FoxSignInMarker(private val file: File) {
    data class Mark(val attempt: Long, val phase: String, val instance: String? = null, val gen: Long = 0, val at: Long = 0)

    fun read(): Mark? {
        if (!file.isFile) return null
        val m = try {
            MiniJson.parse(file.readText().take(1024), 2) as? Map<*, *>
        } catch (_: Exception) {
            null
        } ?: return Mark(0, PHASE_CORRUPT)
        val phase = m["phase"] as? String ?: return Mark(0, PHASE_CORRUPT)
        return Mark((m["attempt"] as? Long) ?: 0, phase, (m["instance"] as? String)?.takeIf { FoxCoreStatus.validInstance(it) }, (m["gen"] as? Long) ?: 0, (m["at"] as? Long) ?: 0)
    }

    @Throws(IOException::class)
    fun write(mark: Mark) {
        file.parentFile?.mkdirs()
        val tmp = File(file.parentFile, file.name + ".tmp")
        val body = MiniJson.write(linkedMapOf<String, Any?>("v" to 1L, "attempt" to mark.attempt, "phase" to mark.phase, "instance" to mark.instance, "gen" to mark.gen, "at" to mark.at))
        FileOutputStream(tmp).use { it.write(body.toByteArray()); it.flush(); it.fd.sync() }
        if (!tmp.renameTo(file)) {
            tmp.delete()
            throw IOException("marker rename failed")
        }
    }

    fun clear() {
        file.delete()
    }

    companion object {
        const val FILE_NAME = "signin.marker"
        const val PHASE_PAGE = "page"
        const val PHASE_EXCHANGED = "exchanged"
        const val PHASE_COMMITTED = "committed"
        const val PHASE_CORRUPT = "corrupt"
    }
}

class FoxSignInController(
    private val core: FoxSignInCore,
    private val vault: FoxVault,
    val account: FoxAccountMachine,
    private val marker: FoxSignInMarker,
    private val scheduler: FoxSignInScheduler,
    /// null = a sign-in may start; else the refusal code (release build,
    /// flag off, WebView without WEB_MESSAGE_LISTENER …). Checked on begin.
    private val policy: () -> String?,
    /// A Fox VPN session runs (the core refuses an exchange then; the UI
    /// asks the person to stop Fox first — never stopped silently).
    private val foxRunning: () -> Boolean,
    private val clock: () -> Long = System::currentTimeMillis,
    private val log: (String) -> Unit = {},
    private val dns: List<String>? = null,
) {
    companion object {
        const val POLL_MS = 3_000L
        const val MAX_TRANSIENT = 5
        const val MAX_CORE_LOST = 2
        const val MAX_COMMIT_RETRY = 3
        const val TICK_MS = 15_000L

        /// Exchange codes that no retry can fix.
        private val FATAL = setOf(FoxFailurePolicy.E_UNSUPPORTED, FoxFailurePolicy.E_CONFIG, FoxFailurePolicy.E_REGION)
    }

    val browser = FoxBrowserSignIn(clock)
    private val lock = Any()
    private var ui = FoxSignInUi(0, FoxSignInUi.IDLE)
    private val listeners = mutableListOf<(FoxSignInUi) -> Unit>()

    // per-attempt bookkeeping (guarded by lock)
    private var expectedEmail: String? = null
    private var accountEmail: String? = null
    private var transient = 0
    private var coreLost = 0
    private var commitRetries = 0
    /// A job (exchange or commit) is running for the attempt.
    @Volatile private var working = false
    /// The last core call failed at the IPC layer (:fox died / timed out):
    /// re-bind and re-load (status()) before the next exchange.
    @Volatile private var reconnect = false

    fun ui(): FoxSignInUi = synchronized(lock) { ui }

    fun addListener(l: (FoxSignInUi) -> Unit) = synchronized(lock) { listeners += l }

    /// For FoxEngineOwner.start: a sign-in owns the core right now (the core
    /// would answer busy too; this refuses before any IPC).
    fun busy(): Boolean = synchronized(lock) { working || (browser.current()?.let { !it.ended } == true) }

    private fun publish(next: FoxSignInUi) {
        ui = next
        val ls = listeners.toList()
        log("ui ${next.state} attempt=${next.attempt} reason=${next.reason}")
        ls.forEach { runCatching { it(next) } }
    }

    private fun apply(events: List<FoxAccountEvent>) {
        for (e in events) {
            val t = account.apply(e)
            if (!t.accepted) log("account: ${t.rejection}")
        }
    }

    private fun mark(m: FoxSignInMarker.Mark) {
        try {
            marker.write(m)
        } catch (e: IOException) {
            log("marker write failed: ${e.javaClass.simpleName}") // restoration degrades to INTERRUPTED
        }
    }

    // ------------------------------------------------------------ begin

    /// Opens a new attempt. [expected] = the stored account email when
    /// re-authenticating (Expired/Revoked); null for a first sign-in.
    fun begin(expected: String? = null): FoxSignInUi = synchronized(lock) {
        policy()?.let { return refuse(it) }
        if (foxRunning()) return refuse("fox_running")
        val st = core.status() ?: return refuse("core_unavailable")
        if (!st.supportsBrowserSignIn) return refuse(FoxFailurePolicy.E_UNSUPPORTED) // pinned release core: BLOCKED by design
        if (st.capabilities?.contains(FoxBundledCore.CAP_TEST_HARNESS) == true && policy() != null) return refuse("harness_core")
        when (account.state) {
            is FoxAccountState.Authenticated -> return refuse("signed_in") // sign out first (one account)
            is FoxAccountState.RecoveryRequired -> return refuse("vault_recovery_required")
            else -> Unit
        }
        val (a, step) = browser.begin(expected)
        expectedEmail = expected
        accountEmail = null
        transient = 0
        coreLost = 0
        commitRetries = 0
        apply(step.events)
        mark(FoxSignInMarker.Mark(a.id, FoxSignInMarker.PHASE_PAGE, at = clock()))
        publish(FoxSignInUi(a.id, FoxSignInUi.PAGE))
        scheduleTick(a.id)
        ui
    }

    private fun refuse(code: String): FoxSignInUi {
        log("begin refused: $code")
        publish(FoxSignInUi(0, FoxSignInUi.REFUSED, code))
        return ui
    }

    private fun scheduleTick(id: Long) {
        scheduler.schedule(TICK_MS) {
            synchronized(lock) {
                val a = browser.current()
                if (a == null || a.id != id || a.ended) return@synchronized
                val s = browser.tick()
                syncEndedLocked(id)
                if (s.accepted) {
                    apply(s.events)
                    marker.clear()
                    publish(FoxSignInUi(id, FoxSignInUi.TIMED_OUT, "deadline"))
                } else {
                    scheduleTick(id)
                }
            }
        }
    }

    // ------------------------------------------------------------ page

    /// A WebChannel message from the sign-in WebView for attempt [id].
    /// [origin]/[isMainFrame] MUST come from the WebView framework
    /// (WebMessageListener.onPostMessage sourceOrigin / isMainFrame).
    /// Returns the JSON to post back to the page, or null.
    fun onPageMessage(id: Long, origin: String?, isMainFrame: Boolean, raw: String?): String? = synchronized(lock) {
        val (r, step) = browser.onPageMessage(id, origin, isMainFrame, raw)
        when (r) {
            is FoxWebChannelGate.Result.Reply -> return r.json
            is FoxWebChannelGate.Result.Rejected -> { log("page message rejected: ${r.reason}"); return null }
            is FoxWebChannelGate.Result.Ignored -> return null
            is FoxWebChannelGate.Result.Captured -> {
                if (!step.accepted) { log("session refused: ${step.why}"); return null }
                apply(step.events)
                if (r.session.keyMaterialDropped) log("sync key material dropped")
                publish(FoxSignInUi(id, if (r.session.verified) FoxSignInUi.CONFIRMING else FoxSignInUi.VERIFICATION_PENDING))
                if (!working) scheduleExchange(id, 0)
                return null
            }
        }
    }

    // ------------------------------------------------------------ exchange

    private fun scheduleExchange(id: Long, delay: Long) {
        working = true
        scheduler.schedule(delay) { runExchange(id) }
    }

    /// FoxBrowserSignIn ends an attempt by itself when its deadline passed
    /// (inside live()); make that visible: account event + UI + marker.
    private fun syncEndedLocked(id: Long) {
        val a = browser.current() ?: return
        if (a.id != id || !a.ended || ui.attempt != id || ui.terminal) return
        if (a.phase == FoxBrowserSignIn.Phase.TIMED_OUT) {
            apply(listOf(FoxAccountEvent.LoginCancelled))
            marker.clear()
            publish(FoxSignInUi(id, FoxSignInUi.TIMED_OUT, "deadline"))
        }
    }

    private fun runExchange(id: Long) {
        val job = synchronized(lock) {
            browser.takeExchangeJob(id) ?: run { working = false; syncEndedLocked(id); null }
        } ?: return
        val token = job.first
        if (reconnect) {
            reconnect = false
            runCatching { core.status() } // FoxCoreClientSignInCore: bind + LOAD in the new :fox
        }
        val reply = try {
            core.exchangeSession(FoxExchangeRequest(token, 0, false, dns))
        } catch (e: Exception) {
            FoxExchangeReply.failed("${FoxFailurePolicy.E_IPC}: ${e.javaClass.simpleName}")
        }
        log("exchange: $reply")
        var abandon: FoxExchangeReply? = null
        var endStale = false
        var commit = false
        synchronized(lock) {
            val a = browser.current()
            if (a == null || a.id != id || a.ended) {
                // cancelled / superseded / timed out while the call was in flight
                browser.onExchangeResult(id, token, reply.outcome())
                if (reply.ok) abandon = reply else endStale = true
                working = false
            } else if (reply.ok && !browser.isCurrentSession(id, token)) {
                // the page signed in again (maybe as another account) while
                // this call ran: never bind or use the older session's token
                browser.onExchangeResult(id, token, reply.outcome())
                abandon = reply
                scheduleExchange(id, 0)
            } else if (reply.ok && !bindingOk(id, reply)) {
                val why = bindingProblem(id, reply)
                browser.onExchangeResult(id, token, FoxExchangeOutcome.Failed("E_BINDING"))
                apply(browser.fail(id, why).events)
                abandon = reply
                working = false
                marker.clear()
                publish(FoxSignInUi(id, FoxSignInUi.FAILED, why))
            } else {
                val outcome = reply.outcome()
                val step = browser.onExchangeResult(id, token, outcome)
                apply(step.events)
                when (outcome) {
                    is FoxExchangeOutcome.Exchanged -> if (step.accepted) {
                        accountEmail = reply.accountEmail
                        transient = 0
                        mark(FoxSignInMarker.Mark(id, FoxSignInMarker.PHASE_EXCHANGED, reply.instance, reply.gen, clock()))
                        publish(FoxSignInUi(id, FoxSignInUi.FINISHING, accountHint = FoxSignInUi.mask(accountEmail)))
                        commit = true // as its own job: the EXCHANGED mark is durable before it runs
                    } else {
                        // the page signed in again meanwhile: this older session's token is not used
                        abandon = reply
                        scheduleExchange(id, 0)
                    }
                    FoxExchangeOutcome.Unverified, FoxExchangeOutcome.Cancelled -> {
                        if (ui.state != FoxSignInUi.VERIFICATION_PENDING) publish(FoxSignInUi(id, FoxSignInUi.VERIFICATION_PENDING))
                        scheduleExchange(id, POLL_MS)
                    }
                    FoxExchangeOutcome.Invalid -> {
                        working = false
                        if (step.why == "retry_newer") scheduleExchange(id, 0) else {
                            endStale = false // FxA refused it: nothing to end
                            marker.clear()
                            publish(FoxSignInUi(id, FoxSignInUi.FAILED, "session_invalid"))
                        }
                    }
                    FoxExchangeOutcome.Busy -> {
                        working = false
                        marker.clear()
                        publish(FoxSignInUi(id, FoxSignInUi.FAILED, "fox_running"))
                    }
                    is FoxExchangeOutcome.Failed -> {
                        transient++
                        if (outcome.code == FoxFailurePolicy.E_IPC) reconnect = true
                        if (outcome.code in FATAL || transient > MAX_TRANSIENT) {
                            apply(browser.fail(id, "exchange_" + outcome.code).events)
                            working = false
                            endStale = true // session may be confirmed and alive: end it
                            marker.clear()
                            publish(FoxSignInUi(id, FoxSignInUi.FAILED, "exchange_" + outcome.code, retryable = false))
                        } else {
                            scheduleExchange(id, POLL_MS * transient)
                        }
                    }
                }
            }
        }
        abandon?.let { abandonExchanged(it, token) }
        if (endStale) endSessionQuietly(token)
        if (commit) scheduler.schedule(0) { runCommit(id, token, reply) }
    }

    private fun bindingProblem(id: Long, reply: FoxExchangeReply): String {
        val fxa = reply.accountEmail ?: return "account_unconfirmed" // a core without account_email: never bind blind
        val page = browser.capturedEmail(id)
        if (page != null && !page.equals(fxa, ignoreCase = true)) return "account_mismatch"
        val exp = expectedEmail
        if (exp != null && !exp.equals(fxa, ignoreCase = true)) return "account_mismatch"
        return ""
    }

    private fun bindingOk(id: Long, reply: FoxExchangeReply) = bindingProblem(id, reply).isEmpty()

    /// A token the core holds for a session this attempt will not use: drop
    /// the core's copy (ACK drop — only valid while it is the newest) and
    /// end the session. The vault is never touched.
    private fun abandonExchanged(reply: FoxExchangeReply, token: String) {
        val inst = reply.instance
        if (inst != null && reply.gen > 0) {
            val r = runCatching { core.ackCredential(inst, reply.gen, true) }.getOrNull()
            log("abandon: drop ok=${r?.ok} detail=${r?.detail}")
        }
        endSessionQuietly(token)
    }

    private fun endSessionQuietly(token: String): Boolean {
        fun once() = runCatching { core.endSession(FoxEndSessionRequest(token)) }.getOrElse { FoxEndSessionReply.failed(FoxFailurePolicy.E_IPC) }
        var r = once()
        // M4.6.2 (mock E2E row T5): :fox died after the commit — the link
        // refuses with E_IPC until it is re-bound/re-loaded. The session
        // token is still in this job, so re-load once and end it, instead of
        // leaving the FxA session open until it expires.
        if (!r.ok && r.errorCode == FoxFailurePolicy.E_IPC && runCatching { core.status() }.getOrNull() != null) r = once()
        log("end session: ok=${r.ok} code=${r.errorCode}")
        return r.ok
    }

    // ------------------------------------------------------------ commit

    /// TAKE must return exactly the token the exchange produced.
    private class BindingPort(private val core: FoxSignInCore, private val instance: String, private val gen: Long) : FoxCredentialPort {
        override fun takeCredential(): FoxTakenCredential {
            val t = core.takeCredential()
            if (!t.ok) return t
            if (t.instance != instance || t.gen != gen) return FoxTakenCredential.failed("E_BINDING: take does not match the exchange", instance = t.instance, gen = t.gen)
            return t
        }

        override fun ackCredential(instance: String, gen: Long, drop: Boolean): FoxAckReply = core.ackCredential(instance, gen, drop)
    }

    private fun runCommit(id: Long, token: String, reply: FoxExchangeReply) {
        val inst = reply.instance!!
        val rotation = FoxCredentialRotation(vault, BindingPort(core, inst, reply.gen))
        val outcome = try {
            rotation.beforeStop(FoxCoreStatus.instanceIdOf(inst) ?: 0L, ackCapable = true)
        } catch (e: Exception) {
            FoxCredentialRotation.Outcome.TakeFailed(FoxFailurePolicy.E_IPC)
        }
        log("commit: $outcome")
        // M4.6.2 (found by the Kotlin→JNI→core mock E2E, row T4): after a :fox
        // death the REAL link refuses TAKE with E_IPC "core not loaded" — it
        // never answers E_STATE/new-instance like the scripted mock did — so a
        // plain commit retry could only fail (commit_E_IPC) and cost the
        // sign-in although the FxA session is still open (two-phase). On an
        // IPC failure, re-bind/re-load (status()) and, when the core that
        // answers is not the instance that holds our exchange, exchange again.
        val coreRestarted = (outcome as? FoxCredentialRotation.Outcome.TakeFailed)?.code == FoxFailurePolicy.E_IPC &&
            runCatching { core.status() }.getOrNull()?.instance.let { it != null && it != inst }
        if (coreRestarted) log("commit: core restarted (new instance) — the exchange's token died with the old :fox")
        var end = false
        var reExchange = false
        var abandon = false
        synchronized(lock) {
            val a = browser.current()
            val stillOurs = a != null && a.id == id && !a.ended
            when (outcome) {
                is FoxCredentialRotation.Outcome.Persisted, is FoxCredentialRotation.Outcome.Confirmed -> {
                    val gen = (outcome as? FoxCredentialRotation.Outcome.Persisted)?.generation ?: (vault.state() as? VaultState.Ready)?.generation ?: 0L
                    if (stillOurs) apply(browser.onCommitted(id, gen).events)
                    else apply(listOf(FoxAccountEvent.RestoredFromVault(vault.state())))
                    mark(FoxSignInMarker.Mark(id, FoxSignInMarker.PHASE_COMMITTED, inst, reply.gen, clock()))
                    working = false
                    end = true
                }
                is FoxCredentialRotation.Outcome.NothingHeld, is FoxCredentialRotation.Outcome.Unchanged -> reExchange = true
                is FoxCredentialRotation.Outcome.TakeFailed ->
                    if (outcome.code == "E_BINDING" || outcome.code == FoxFailurePolicy.E_STATE || coreRestarted) reExchange = true
                    else if (++commitRetries <= MAX_COMMIT_RETRY && stillOurs) {
                        scheduler.schedule(POLL_MS) { runCommit(id, token, reply) }
                    } else {
                        apply(browser.fail(id, "commit_" + outcome.code).events)
                        working = false
                        abandon = true
                        marker.clear()
                        publish(FoxSignInUi(id, FoxSignInUi.FAILED, "commit_" + outcome.code))
                    }
                is FoxCredentialRotation.Outcome.VaultFailed -> {
                    // §9.8: NO ACK. The core keeps the unacked token; the account is not authenticated.
                    outcome.recovery?.let { apply(listOf(FoxAccountEvent.VaultRecovery(it))) }
                    working = false
                    publish(FoxSignInUi(id, FoxSignInUi.FAILED, "vault_" + outcome.reason.name.lowercase(), retryable = outcome.recovery == null, accountHint = FoxSignInUi.mask(accountEmail)))
                }
            }
            if (reExchange) {
                // :fox died after the exchange (new instance, nothing held) or
                // its newest token is not ours: the session is still alive
                // (two-phase), so exchange it again — bounded.
                if (stillOurs && ++coreLost <= MAX_CORE_LOST && browser.onCoreLost(id).accepted) {
                    mark(FoxSignInMarker.Mark(id, FoxSignInMarker.PHASE_PAGE, at = clock()))
                    publish(FoxSignInUi(id, FoxSignInUi.CONFIRMING, "core_restarted"))
                    scheduleExchange(id, 0)
                } else {
                    if (stillOurs) apply(browser.fail(id, "core_lost").events)
                    working = false
                    marker.clear()
                    publish(FoxSignInUi(id, FoxSignInUi.FAILED, "core_lost"))
                    abandon = false
                    end = false
                    endSessionLater(token)
                }
            }
        }
        if (abandon) abandonExchanged(reply, token)
        if (end) {
            val ended = endSessionQuietly(token)
            synchronized(lock) {
                marker.clear()
                publish(FoxSignInUi(id, FoxSignInUi.DONE, accountHint = FoxSignInUi.mask(accountEmail), sessionLeftOpen = !ended))
            }
        }
    }

    private fun endSessionLater(token: String) = scheduler.schedule(0) { endSessionQuietly(token) }

    /// The person retries a commit that failed on the vault (FINISHING → DONE).
    fun retryCommit(id: Long): Boolean {
        val a = synchronized(lock) { browser.current()?.takeIf { it.id == id && !it.ended && it.phase == FoxBrowserSignIn.Phase.EXCHANGED } } ?: return false
        val ex = a.exchanged ?: return false
        val tokenOf = synchronized(lock) { browser.takeSessionForCommit(id) } ?: return false
        val inst = synchronized(lock) { (marker.read()?.instance) } ?: return false
        working = true
        scheduler.schedule(0) { runCommit(id, tokenOf, FoxExchangeReply(true, inst, ex.gen, true, true, true, false, accountEmail, false, null, null)) }
        return true
    }

    // ------------------------------------------------------------ cancel

    /// The person closed the page / pressed Cancel. During FINISHING the
    /// commit completes first (the core holds the token; dropping it here
    /// would lose a sign-in the person completed) unless the vault refused,
    /// in which case the attempt is abandoned: drop + end session.
    fun cancel(id: Long): FoxSignInUi {
        var abandonToken: String? = null
        var abandonReply: FoxExchangeReply? = null
        synchronized(lock) {
            val a = browser.current()
            if (a == null || a.id != id || a.ended) return ui
            if (a.phase == FoxBrowserSignIn.Phase.EXCHANGED) {
                if (working) return ui // commit in progress: finishes, then DONE
                // a vault failure left the attempt EXCHANGED: give up on it
                val ex = a.exchanged
                abandonToken = browser.takeSessionForCommit(id)
                val inst = marker.read()?.instance
                if (ex != null && inst != null) abandonReply = FoxExchangeReply(true, inst, ex.gen, true, true, true, false, null, false, null, null)
                apply(browser.fail(id, "abandoned").events)
            } else {
                val s = browser.cancel(id)
                apply(s.events)
                // an exchange in flight returns later and is abandoned by runExchange
            }
            marker.clear()
            publish(FoxSignInUi(id, FoxSignInUi.CANCELLED, "closed"))
        }
        val t = abandonToken
        if (t != null) scheduler.schedule(0) { abandonReply?.let { abandonExchanged(it, t) } ?: endSessionQuietly(t) }
        return ui()
    }

    // ------------------------------------------------------------ restart

    /// App (main process) start: finish or close out an attempt a previous
    /// process left behind. The session token died with that process.
    ///  * PAGE (no exchange reply seen) → INTERRUPTED; the core is not touched.
    ///  * EXCHANGED(instance, gen) — binding was checked before this mark was
    ///    written → if the SAME :fox instance still holds exactly that gen,
    ///    commit it (TAKE → vault → ACK): the sign-in survives the restart.
    ///    The session cannot be ended any more (token gone): sessionLeftOpen.
    ///  * COMMITTED → the vault has it; only the session end was lost.
    fun restore(): FoxSignInUi {
        val m = marker.read() ?: return ui()
        log("restore: phase=${m.phase} attempt=${m.attempt}")
        val result: FoxSignInUi = when (m.phase) {
            FoxSignInMarker.PHASE_EXCHANGED -> {
                val inst = m.instance
                val st = runCatching { core.status() }.getOrNull()
                val c = st?.credential
                if (inst != null && st != null && st.instance == inst && c != null && c.held && c.gen == m.gen) {
                    val o = FoxCredentialRotation(vault, BindingPort(core, inst, m.gen)).beforeStop(FoxCoreStatus.instanceIdOf(inst) ?: 0L, ackCapable = true)
                    log("restore commit: $o")
                    if (o is FoxCredentialRotation.Outcome.Persisted || o is FoxCredentialRotation.Outcome.Confirmed) {
                        synchronized(lock) { apply(listOf(FoxAccountEvent.RestoredFromVault(vault.state()))) }
                        FoxSignInUi(m.attempt, FoxSignInUi.DONE, "restored", sessionLeftOpen = true)
                    } else FoxSignInUi(m.attempt, FoxSignInUi.INTERRUPTED, "restore_commit_failed", sessionLeftOpen = true)
                } else FoxSignInUi(m.attempt, FoxSignInUi.INTERRUPTED, "core_restarted", sessionLeftOpen = true)
            }
            FoxSignInMarker.PHASE_COMMITTED -> FoxSignInUi(m.attempt, FoxSignInUi.DONE, "restored", sessionLeftOpen = true)
            else -> FoxSignInUi(m.attempt, FoxSignInUi.INTERRUPTED, "app_restarted")
        }
        marker.clear()
        synchronized(lock) { publish(result) }
        return result
    }
}
