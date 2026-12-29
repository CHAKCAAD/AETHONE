package com.chakcaad.aethone.fox

import com.chakcaad.aethone.fox.vault.FoxAccountEvent
import com.chakcaad.aethone.fox.vault.FoxAccountMachine
import com.chakcaad.aethone.fox.vault.FoxAccountState
import com.chakcaad.aethone.shield.MiniJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/// M4.6 browser sign-in gate + attempt lifecycle. Mock-only: no WebView, no
/// network, every token is a made-up local value.
class FoxBrowserSignInTest {
    private val origin = "https://accounts.firefox.com"
    private val tok1 = "1".repeat(64)
    private val tok2 = "2".repeat(64)
    private val uid = "a".repeat(32)

    private fun envelope(command: String, data: Map<String, Any?>?, messageId: Any? = "m1", id: String = "account_updates", asString: Boolean = true): String {
        val msg = linkedMapOf<String, Any?>("command" to command, "messageId" to messageId)
        if (data != null) msg["data"] = data
        val detail = MiniJson.write(mapOf("id" to id, "message" to msg))
        return if (asString) MiniJson.write(detail) else detail
    }

    private fun login(token: String, email: String = "p@example.invalid", verified: Boolean = false, extra: Map<String, Any?> = emptyMap()) =
        envelope("fxaccounts:login", mapOf("sessionToken" to token, "uid" to uid, "email" to email, "verified" to verified) + extra)

    // ---- origin / frame / navigation -------------------------------------

    @Test fun originMustBeExactAccountsHostAndMainFrame() {
        assertTrue(FoxSignInOrigin.trusted("https://accounts.firefox.com", true))
        assertTrue(FoxSignInOrigin.trusted("https://accounts.firefox.com/", true))
        for (o in listOf("http://accounts.firefox.com", "https://accounts.firefox.com.evil.example", "https://evil.accounts.firefox.com",
                "https://support.mozilla.org", "https://accounts.google.com", "null", "", "file://")) {
            assertFalse(o, FoxSignInOrigin.trusted(o, true))
        }
        assertFalse(FoxSignInOrigin.trusted(null, true))
        assertFalse("sub-frame of the right origin", FoxSignInOrigin.trusted(origin, false))
    }

    @Test fun gateRejectsUntrustedSendersBeforeParsing() {
        val g = FoxWebChannelGate(1)
        assertEquals(FoxWebChannelGate.Result.Rejected("untrusted_sender"), g.handle("https://support.mozilla.org", true, login(tok1)))
        assertEquals(FoxWebChannelGate.Result.Rejected("untrusted_sender"), g.handle(origin, false, login(tok1)))
        // and the token from the untrusted message was not remembered:
        assertTrue(g.handle(origin, true, login(tok1)) is FoxWebChannelGate.Result.Captured)
    }

    @Test fun navigationPolicy() {
        val d = FoxSignInNavigation::decide
        assertEquals(FoxSignInNavigation.Decision.ALLOW, d("https://accounts.firefox.com/signin?x=1", false))
        assertEquals(FoxSignInNavigation.Decision.ALLOW, d("https://ACCOUNTS.firefox.com:443/", false))
        assertEquals(FoxSignInNavigation.Decision.OPEN_EXTERNALLY, d("https://support.mozilla.org/kb/x", false))
        assertEquals(FoxSignInNavigation.Decision.OPEN_EXTERNALLY, d("https://accounts.google.com/o/oauth2", false))
        assertEquals(FoxSignInNavigation.Decision.ALLOW, d("https://accounts.google.com/o/oauth2", true))
        for (u in listOf("http://accounts.firefox.com/", "javascript:alert(1)", "data:text/html,x", "file:///sdcard/x",
                "intent://x#Intent;end", "https://accounts.firefox.com@evil.example/", "https://accounts.firefox.com:8443/")) {
            assertEquals(u, FoxSignInNavigation.Decision.BLOCK, d(u, false))
        }
    }

    // ---- WebChannel protocol ----------------------------------------------

    @Test fun statusAndCanLinkReplies() {
        val g = FoxWebChannelGate(1)
        val st = g.handle(origin, true, envelope("fxaccounts:fxa_status", mapOf("service" to "sync"), messageId = "42"))
        val reply = MiniJson.parse((st as FoxWebChannelGate.Result.Reply).json) as Map<*, *>
        assertEquals("account_updates", reply["id"])
        val m = reply["message"] as Map<*, *>
        assertEquals("fxaccounts:fxa_status", m["command"]); assertEquals("42", m["messageId"])
        val data = m["data"] as Map<*, *>
        assertTrue(data.containsKey("signedInUser")); assertNull(data["signedInUser"])
        val cl = g.handle(origin, true, envelope("fxaccounts:can_link_account", mapOf("email" to "x@example.invalid"), asString = false))
        assertTrue((cl as FoxWebChannelGate.Result.Reply).json.contains("\"ok\":true"))
    }

    @Test fun reauthOnlyLinksTheExpectedAccount() {
        val g = FoxWebChannelGate(1, expectedEmail = "Me@Example.invalid")
        val no = g.handle(origin, true, envelope("fxaccounts:can_link_account", mapOf("email" to "other@example.invalid")))
        assertTrue((no as FoxWebChannelGate.Result.Reply).json.contains("\"ok\":false"))
        val yes = g.handle(origin, true, envelope("fxaccounts:can_link_account", mapOf("email" to "me@example.invalid")))
        assertTrue((yes as FoxWebChannelGate.Result.Reply).json.contains("\"ok\":true"))
        assertEquals(FoxWebChannelGate.Result.Rejected("account_mismatch"), g.handle(origin, true, login(tok1, email = "other@example.invalid")))
        assertTrue(g.handle(origin, true, login(tok1, email = "ME@example.invalid")) is FoxWebChannelGate.Result.Captured)
    }

    @Test fun loginCapturedOnceDuplicatesIgnoredNewSessionSupersedes() {
        val g = FoxWebChannelGate(7)
        val c1 = g.handle(origin, true, login(tok1)) as FoxWebChannelGate.Result.Captured
        assertEquals(7, c1.session.attemptId); assertFalse(c1.supersedes); assertEquals(tok1, c1.session.sessionToken)
        assertEquals(FoxWebChannelGate.Result.Ignored("duplicate"), g.handle(origin, true, login(tok1, verified = true)))
        val c2 = g.handle(origin, true, login(tok2)) as FoxWebChannelGate.Result.Captured
        assertTrue(c2.supersedes)
    }

    @Test fun malformedAndHostileMessages() {
        val g = FoxWebChannelGate(1)
        assertEquals(FoxWebChannelGate.Result.Rejected("malformed"), g.handle(origin, true, "{not json"))
        assertEquals(FoxWebChannelGate.Result.Rejected("size"), g.handle(origin, true, "x".repeat(FoxWebChannelGate.MAX_MESSAGE_CHARS + 1)))
        assertEquals(FoxWebChannelGate.Result.Rejected("size"), g.handle(origin, true, null))
        assertEquals(FoxWebChannelGate.Result.Ignored("other_channel"), g.handle(origin, true, envelope("fxaccounts:login", mapOf("sessionToken" to tok1), id = "evil")))
        assertEquals(FoxWebChannelGate.Result.Rejected("bad_session"), g.handle(origin, true, login("ABC")))
        assertEquals(FoxWebChannelGate.Result.Rejected("bad_session"), g.handle(origin, true, login(tok1.uppercase().replace('1', 'A'))))
        assertEquals(FoxWebChannelGate.Result.Rejected("no_session"), g.handle(origin, true, envelope("fxaccounts:login", mapOf("token" to tok1))))
        assertEquals(FoxWebChannelGate.Result.Rejected("bad_uid"), g.handle(origin, true, envelope("fxaccounts:login", mapOf("sessionToken" to tok1, "uid" to "zz"))))
        assertEquals(FoxWebChannelGate.Result.Rejected("malformed"), g.handle(origin, true, envelope("fxaccounts:login", null)))
        assertEquals(FoxWebChannelGate.Result.Ignored("unknown_command"), g.handle(origin, true, envelope("fxaccounts:pair_heartbeat", emptyMap())))
        // deep nesting is refused by the parser bound
        assertEquals(FoxWebChannelGate.Result.Rejected("malformed"), g.handle(origin, true, "[".repeat(100) + "]".repeat(100)))
    }

    @Test fun oauthLoginIsRefused() {
        val g = FoxWebChannelGate(1)
        val r = g.handle(origin, true, envelope("fxaccounts:oauth_login", mapOf("code" to "c", "state" to "s", "sessionToken" to tok1)))
        assertEquals(FoxWebChannelGate.Result.Rejected("oauth_login_unsupported"), r)
    }

    @Test fun syncKeyMaterialIsDroppedAndTokenNeverPrinted() {
        val g = FoxWebChannelGate(1)
        val c = g.handle(origin, true, login(tok1, extra = mapOf("keyFetchToken" to "b".repeat(64), "unwrapBKey" to "c".repeat(64)))) as FoxWebChannelGate.Result.Captured
        assertTrue(c.session.keyMaterialDropped)
        val printed = c.toString() + c.session.toString()
        assertFalse(printed.contains(tok1)); assertFalse(printed.contains("b".repeat(64))); assertFalse(printed.contains("c".repeat(64)))
        // the session object has no field for key material at all
        assertFalse(FoxCapturedSession::class.java.declaredFields.any { it.name.contains("key", ignoreCase = true) && it.type == String::class.java })
    }

    @Test fun closedGateRejectsEverything() {
        val g = FoxWebChannelGate(1)
        g.close()
        assertEquals(FoxWebChannelGate.Result.Rejected("closed"), g.handle(origin, true, login(tok1)))
        assertEquals(FoxWebChannelGate.Result.Rejected("closed"), g.handle(origin, true, envelope("fxaccounts:fxa_status", emptyMap())))
    }

    @Test fun exchangeOutcomeClassification() {
        assertEquals(FoxExchangeOutcome.Exchanged("ab", 1), FoxExchangeOutcome.classify(true, "ab", 1, null, null))
        assertEquals(FoxExchangeOutcome.Unverified, FoxExchangeOutcome.classify(false, "ab", 0, "E_AUTH", "session_unverified"))
        assertEquals(FoxExchangeOutcome.Invalid, FoxExchangeOutcome.classify(false, "ab", 0, "E_AUTH", "session_invalid"))
        assertEquals(FoxExchangeOutcome.Cancelled, FoxExchangeOutcome.classify(false, "ab", 0, "E_STATE", "cancelled"))
        assertEquals(FoxExchangeOutcome.Busy, FoxExchangeOutcome.classify(false, "ab", 0, "E_STATE", "busy"))
        assertEquals(FoxExchangeOutcome.Failed("E_UPSTREAM"), FoxExchangeOutcome.classify(false, "ab", 0, "E_UPSTREAM", null))
        assertEquals(FoxExchangeOutcome.Failed("E_UNKNOWN"), FoxExchangeOutcome.classify(true, null, 0, null, null))
    }

    // ---- attempt lifecycle + account machine ------------------------------

    private class Rig {
        var now = 1_000L
        val signIn = FoxBrowserSignIn { now }
        val machine = FoxAccountMachine()
        fun apply(step: FoxBrowserSignIn.Step) = step.events.forEach { assertTrue("$it rejected", machine.apply(it).accepted) }
    }

    @Test fun happyPathUnverifiedThenConfirmedThenCommitted() {
        val r = Rig()
        val (a, s0) = r.signIn.begin(); r.apply(s0)
        assertNull("nothing captured yet", r.signIn.takeExchangeJob(a.id))
        val (_, s1) = r.signIn.onPageMessage(a.id, origin, true, login(tok1)); r.apply(s1)
        assertTrue(r.machine.state is FoxAccountState.VerificationPending)
        val (t, wait) = r.signIn.takeExchangeJob(a.id)!!
        assertEquals(tok1, t); assertEquals(FoxBrowserSignIn.EXCHANGE_WAIT_MS, wait)
        assertNull("one call in flight", r.signIn.takeExchangeJob(a.id))
        // person still typing the emailed code
        r.apply(r.signIn.onExchangeResult(a.id, tok1, FoxExchangeOutcome.Unverified))
        assertEquals(FoxBrowserSignIn.Phase.CONFIRMING, a.phase)
        r.signIn.takeExchangeJob(a.id)!!
        r.apply(r.signIn.onExchangeResult(a.id, tok1, FoxExchangeOutcome.Exchanged("9f3c2a71d04be655", 1)))
        assertEquals(FoxBrowserSignIn.Phase.EXCHANGED, a.phase)
        assertFalse("never authenticated before the vault commit", r.machine.state is FoxAccountState.Authenticated)
        assertFalse("page close cannot drop a held token", r.signIn.cancel(a.id).accepted)
        r.apply(r.signIn.onCommitted(a.id, 1))
        assertEquals(FoxAccountState.Authenticated(1), r.machine.state)
        assertEquals(FoxBrowserSignIn.Phase.DONE, a.phase)
        assertTrue(a.gate.isClosed())
        assertFalse("late page message after done", r.signIn.onPageMessage(a.id, origin, true, login(tok2)).second.accepted)
    }

    @Test fun cancelWhileExchangeInFlightAsksForCoreCancel() {
        val r = Rig()
        val (a, s0) = r.signIn.begin(); r.apply(s0)
        r.apply(r.signIn.onPageMessage(a.id, origin, true, login(tok1)).second)
        r.signIn.takeExchangeJob(a.id)!!
        val c = r.signIn.cancel(a.id)
        assertTrue(c.accepted); assertTrue(c.cancelCoreExchange); r.apply(c)
        assertEquals(FoxAccountState.Unauthenticated, r.machine.state)
        // the core's late answer for the cancelled attempt is refused
        assertFalse(r.signIn.onExchangeResult(a.id, tok1, FoxExchangeOutcome.Exchanged("ab", 1)).accepted)
        assertFalse(r.signIn.onCommitted(a.id, 1).accepted)
    }

    @Test fun newAttemptSupersedesOldAndStaleCallbacksAreRefused() {
        val r = Rig()
        val (a1, s0) = r.signIn.begin(); r.apply(s0)
        r.apply(r.signIn.onPageMessage(a1.id, origin, true, login(tok1)).second)
        r.signIn.takeExchangeJob(a1.id)!!
        val (a2, s1) = r.signIn.begin()
        assertTrue(s1.cancelCoreExchange); r.apply(s1)
        assertEquals(FoxBrowserSignIn.Phase.CANCELLED, a1.phase)
        assertTrue(a2.id > a1.id)
        assertFalse(r.signIn.onPageMessage(a1.id, origin, true, login(tok2)).second.accepted)
        assertFalse(r.signIn.onExchangeResult(a1.id, tok1, FoxExchangeOutcome.Exchanged("ab", 1)).accepted)
        assertTrue(r.signIn.onPageMessage(a2.id, origin, true, login(tok2)).second.accepted)
    }

    @Test fun pageSignsInAgainDuringExchange() {
        val r = Rig()
        val (a, s0) = r.signIn.begin(); r.apply(s0)
        r.apply(r.signIn.onPageMessage(a.id, origin, true, login(tok1)).second)
        r.signIn.takeExchangeJob(a.id)!!
        r.apply(r.signIn.onPageMessage(a.id, origin, true, login(tok2)).second) // new session in the same page
        // tok1's session ended at FxA (the page replaced it): not a failure of the attempt
        val inv = r.signIn.onExchangeResult(a.id, tok1, FoxExchangeOutcome.Invalid)
        assertTrue(inv.accepted); assertEquals("retry_newer", inv.why)
        assertEquals(tok2, r.signIn.takeExchangeJob(a.id)!!.first)
        r.apply(r.signIn.onExchangeResult(a.id, tok2, FoxExchangeOutcome.Exchanged("ab", 2)))
        assertEquals(FoxBrowserSignIn.Phase.EXCHANGED, a.phase)
    }

    @Test fun invalidSessionFailsAttempt() {
        val r = Rig()
        val (a, s0) = r.signIn.begin(); r.apply(s0)
        r.apply(r.signIn.onPageMessage(a.id, origin, true, login(tok1)).second)
        r.signIn.takeExchangeJob(a.id)!!
        r.apply(r.signIn.onExchangeResult(a.id, tok1, FoxExchangeOutcome.Invalid))
        assertEquals(FoxBrowserSignIn.Phase.FAILED, a.phase); assertEquals("session_invalid", a.failure)
        assertEquals(FoxAccountState.Unauthenticated, r.machine.state)
    }

    @Test fun foxRunningIsSurfacedNotWorkedAround() {
        val r = Rig()
        val (a, s0) = r.signIn.begin(); r.apply(s0)
        r.apply(r.signIn.onPageMessage(a.id, origin, true, login(tok1)).second)
        r.signIn.takeExchangeJob(a.id)!!
        r.apply(r.signIn.onExchangeResult(a.id, tok1, FoxExchangeOutcome.Busy))
        assertEquals(FoxBrowserSignIn.Phase.FAILED, a.phase); assertEquals("fox_running", a.failure)
    }

    @Test fun transientFailureRetriesWhilePageOpen() {
        val r = Rig()
        val (a, s0) = r.signIn.begin(); r.apply(s0)
        r.apply(r.signIn.onPageMessage(a.id, origin, true, login(tok1)).second)
        r.signIn.takeExchangeJob(a.id)!!
        assertEquals("retry_E_UPSTREAM", r.signIn.onExchangeResult(a.id, tok1, FoxExchangeOutcome.Failed("E_UPSTREAM")).why)
        assertEquals(FoxBrowserSignIn.Phase.CONFIRMING, a.phase)
        assertTrue(r.signIn.takeExchangeJob(a.id) != null)
    }

    @Test fun deadlineEndsAttempt() {
        val r = Rig()
        val (a, s0) = r.signIn.begin(); r.apply(s0)
        r.apply(r.signIn.onPageMessage(a.id, origin, true, login(tok1)).second)
        r.now += FoxBrowserSignIn.DEADLINE_MS + 1
        val t = r.signIn.tick()
        assertTrue(t.accepted); r.apply(t)
        assertEquals(FoxBrowserSignIn.Phase.TIMED_OUT, a.phase)
        assertNull(r.signIn.takeExchangeJob(a.id))
        assertTrue(a.gate.isClosed())
    }

    @Test fun verifiedCaptureSkipsPendingButStillNeedsCommit() {
        val r = Rig()
        val (a, s0) = r.signIn.begin(); r.apply(s0)
        r.apply(r.signIn.onPageMessage(a.id, origin, true, login(tok1, verified = true)).second)
        assertTrue(r.machine.state is FoxAccountState.LoginInProgress)
        r.signIn.takeExchangeJob(a.id)!!
        r.apply(r.signIn.onExchangeResult(a.id, tok1, FoxExchangeOutcome.Exchanged("ab", 1)))
        assertFalse(r.machine.state is FoxAccountState.Authenticated)
        r.apply(r.signIn.onCommitted(a.id, 3))
        assertEquals(FoxAccountState.Authenticated(3), r.machine.state)
    }
}
