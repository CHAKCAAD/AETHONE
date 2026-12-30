package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/// M4.6.1 — WebView/WebChannel audit rows that a JVM can prove, plus the
/// release guard (static: what a release build can contain) and the IPC
/// contract of the exchange messages. Device behaviour of the WebView itself
/// (does Chromium really report sourceOrigin/isMainFrame as documented on
/// every supported version) is NOT provable here: device rows, NOT TESTED.
class FoxSignInSecurityTest {
    private val A = "https://accounts.firefox.com"
    private fun tok(n: Int) = "%064x".format(n)
    private fun login(t: String, email: String? = "u@example.com") =
        """{"id":"account_updates","message":{"command":"fxaccounts:login","data":{"sessionToken":"$t"${if (email != null) ",\"email\":\"$email\"" else ""},"verified":true}}}"""

    // ------------------------------------------------------------ origin / frame

    @Test fun onlyTheExactMainFrameOriginIsTrusted() {
        val ok = listOf(A to true, "$A/" to true)
        val bad = listOf(A to false, "https://accounts.firefox.com.evil.example" to true, "https://evil.example" to true,
            "http://accounts.firefox.com" to true, "https://accounts.firefox.com:8443" to true, "https://ACCOUNTS.firefox.com.evil" to true,
            "null" to true, "" to true, "https://sub.accounts.firefox.com" to true, "https://accounts.firefox.co" to true)
        for ((o, m) in ok) assertTrue(o, FoxSignInOrigin.trusted(o, m))
        for ((o, m) in bad) assertFalse("$o main=$m", FoxSignInOrigin.trusted(o, m))
        assertFalse(FoxSignInOrigin.trusted(null, true))
    }

    @Test fun originClaimedInsidePayloadIsNeverEvidence() {
        val g = FoxWebChannelGate(1)
        val spoof = """{"origin":"$A","sourceOrigin":"$A","isMainFrame":true,"id":"account_updates","message":{"command":"fxaccounts:login","data":{"sessionToken":"${tok(1)}","verified":true}}}"""
        assertEquals(FoxWebChannelGate.Result.Rejected("untrusted_sender"), g.handle("https://evil.example", true, spoof))
        assertEquals(FoxWebChannelGate.Result.Rejected("untrusted_sender"), g.handle(A, false, spoof)) // iframe of the right origin
        // the same payload from the trusted main frame: accepted, the extra keys are ignored
        assertTrue(g.handle(A, true, spoof) is FoxWebChannelGate.Result.Captured)
    }

    @Test fun replayedOrOutOfOrderSessionIsRefused() {
        val g = FoxWebChannelGate(1)
        assertTrue(g.handle(A, true, login(tok(1))) is FoxWebChannelGate.Result.Captured)
        assertEquals(FoxWebChannelGate.Result.Ignored("duplicate"), g.handle(A, true, login(tok(1))))
        val r2 = g.handle(A, true, login(tok(2)))
        assertTrue(r2 is FoxWebChannelGate.Result.Captured && r2.supersedes)
        // an older message arriving late cannot bring the superseded session back
        assertEquals(FoxWebChannelGate.Result.Rejected("replayed_session"), g.handle(A, true, login(tok(1))))
        g.close()
        assertEquals(FoxWebChannelGate.Result.Rejected("closed"), g.handle(A, true, login(tok(3))))
    }

    @Test fun disallowedCommandsAndShapes() {
        val g = FoxWebChannelGate(1)
        assertEquals(FoxWebChannelGate.Result.Rejected("oauth_login_unsupported"),
            g.handle(A, true, """{"id":"account_updates","message":{"command":"fxaccounts:oauth_login","data":{"code":"c","state":"s","redirect":"urn:x"}}}"""))
        for (cmd in listOf("fxaccounts:logout", "fxaccounts:delete", "fxaccounts:change_password", "fxaccounts:firefox_view", "x"))
            assertEquals(cmd, FoxWebChannelGate.Result.Ignored("unknown_command"), g.handle(A, true, """{"id":"account_updates","message":{"command":"$cmd","data":{}}}"""))
        assertEquals(FoxWebChannelGate.Result.Rejected("bad_session"), g.handle(A, true, login("ABC")))
        assertEquals(FoxWebChannelGate.Result.Rejected("bad_session"), g.handle(A, true, login("a".repeat(63) + "B")))
        assertEquals(FoxWebChannelGate.Result.Rejected("size"), g.handle(A, true, "x".repeat(FoxWebChannelGate.MAX_MESSAGE_CHARS + 1)))
        assertEquals(FoxWebChannelGate.Result.Rejected("malformed"), g.handle(A, true, "{"))
        // deep nesting is refused by the parser bound, not a stack overflow
        assertEquals(FoxWebChannelGate.Result.Rejected("malformed"), g.handle(A, true, "[".repeat(5000) + "]".repeat(5000)))
    }

    @Test fun capturedSessionNeverPrintsTheToken() {
        val g = FoxWebChannelGate(1)
        val r = g.handle(A, true, login(tok(7))) as FoxWebChannelGate.Result.Captured
        assertFalse(r.toString().contains(tok(7)))
        assertFalse(r.session.toString().contains(tok(7)))
        assertFalse(FoxExchangeRequest(tok(7)).toString().contains(tok(7)))
        assertFalse(FoxEndSessionRequest(tok(7)).toString().contains(tok(7)))
    }

    // ------------------------------------------------------------ navigation

    @Test fun navigationAllowList() {
        val allow = listOf("$A/", "$A/signin?x=1", "https://ACCOUNTS.FIREFOX.COM/", "$A:443/")
        val block = listOf("http://accounts.firefox.com/", "javascript:alert(1)", "data:text/html,x", "file:///sdcard/x", "intent://x#Intent;end",
            "https://user@accounts.firefox.com/", "https://evil.example\\@accounts.firefox.com/", "$A:8443/", "about:blank", "content://x")
        val external = listOf("https://www.mozilla.org/privacy/", "https://accounts.firefox.com.evil.example/", "https://support.mozilla.org/",
            "https://accounts.google.com/", "https://accounts%2efirefox.com/")
        for (u in allow) assertEquals(u, FoxSignInNavigation.Decision.ALLOW, FoxSignInNavigation.decide(u))
        for (u in block) assertEquals(u, FoxSignInNavigation.Decision.BLOCK, FoxSignInNavigation.decide(u))
        for (u in external) assertEquals(u, FoxSignInNavigation.Decision.OPEN_EXTERNALLY, FoxSignInNavigation.decide(u))
        // third-party IdPs only with the explicit owner switch (default off)
        assertEquals(FoxSignInNavigation.Decision.ALLOW, FoxSignInNavigation.decide("https://accounts.google.com/", allowThirdPartyIdp = true))
    }

    // ------------------------------------------------------------ IPC contract

    @Test fun exchangeIpcValidationNamesFieldsNeverValues() {
        val ok = FoxExchangeRequest(tok(1)).toJson()
        assertNull(FoxIpc.validate(FoxIpc.MSG_EXCHANGE_SESSION, 10, 10, true, setOf(FoxIpc.KEY_REQUEST), ok))
        val bad = listOf(
            """{"session_token":"${tok(1)}","refresh_token":"x"}""",
            """{"session_token":"ABC"}""",
            """{"session_token":"${tok(1)}","wait_ms":900001}""",
            """{"session_token":"${tok(1)}","destroy_session":"no"}""",
            """{"wait_ms":0}""", "[]", "not json")
        for (b in bad) {
            val why = FoxIpc.validate(FoxIpc.MSG_EXCHANGE_SESSION, 10, 10, true, setOf(FoxIpc.KEY_REQUEST), b)
            assertNotNull(b, why)
            assertFalse(why!!.contains(tok(1)))
        }
        assertNotNull("other uid", FoxIpc.validate(FoxIpc.MSG_EXCHANGE_SESSION, 11, 10, true, setOf(FoxIpc.KEY_REQUEST), ok))
        assertNotNull("extra data key", FoxIpc.validate(FoxIpc.MSG_EXCHANGE_SESSION, 10, 10, true, setOf(FoxIpc.KEY_REQUEST, FoxIpc.KEY_CONFIG), ok))
        assertNull(FoxIpc.validate(FoxIpc.MSG_END_SESSION, 10, 10, true, setOf(FoxIpc.KEY_REQUEST), FoxEndSessionRequest(tok(1)).toJson()))
        assertNotNull(FoxIpc.validate(FoxIpc.MSG_END_SESSION, 10, 10, true, setOf(FoxIpc.KEY_REQUEST), """{"session_token":"${tok(1)}","x":1}"""))
    }

    private fun status(caps: List<String>, running: Boolean = false) = MiniJson.write(mapOf("ok" to true, "state" to if (running) "running" else "stopped",
        "listen" to if (running) "127.0.0.1:1824" else null, "api" to 2L, "mode" to "guardian", "instance" to "00000000000000a1", "capabilities" to caps))

    @Test fun linkSendsExchangeOnlyToASignInCapableIdleCore() {
        fun linkWith(caps: List<String>): FoxLink {
            val l = FoxLink()
            l.onBindRequested(); l.onConnected(42)
            val load = l.begin(FoxIpc.MSG_LOAD)!!; l.complete(load, true, """{"version":"x","api":2}""")
            val st = l.begin(FoxIpc.MSG_STATUS)!!; l.complete(st, true, status(caps))
            return l
        }
        val released = linkWith(listOf("credential_ack")) // v0.2.0-guardian.1
        assertNull(released.begin(FoxIpc.MSG_EXCHANGE_SESSION))
        assertTrue(released.signInRefusal()!!.startsWith(FoxFailurePolicy.E_UNSUPPORTED))
        val draft = linkWith(listOf("credential_ack", "session_exchange", "session_end"))
        assertNull(draft.signInRefusal())
        val o = draft.begin(FoxIpc.MSG_EXCHANGE_SESSION)
        assertNotNull(o); draft.complete(o!!, true, "{}")
        // a Fox session running: refused locally (never sent)
        val st = draft.begin(FoxIpc.MSG_STATUS)!!; draft.complete(st, true, status(listOf("credential_ack", "session_exchange", "session_end"), running = true))
        assertEquals(FoxLink.State.RUNNING, draft.state)
        assertNull(draft.begin(FoxIpc.MSG_EXCHANGE_SESSION))
        assertNull(draft.begin(FoxIpc.MSG_END_SESSION))
        // a new :fox process: capability forgotten until its own status says so
        draft.onDisconnected(); draft.onBindRequested(); draft.onConnected(43)
        assertFalse(draft.browserSignIn)
    }

    @Test fun exchangeReplyParsingFailsClosed() {
        assertFalse(FoxExchangeReply.parse(null).ok)
        assertFalse(FoxExchangeReply.parse("{").ok)
        assertFalse("ok without instance/gen is not success", FoxExchangeReply.parse("""{"ok":true}""").ok)
        assertFalse(FoxExchangeReply.parse("""{"ok":"true","instance":"00000000000000a1","gen":1}""").ok)
        val r = FoxExchangeReply.parse("""{"ok":true,"instance":"00000000000000a1","gen":2,"unacked":true,"held":true,"account_email":"a@b.example","already_exchanged":true}""")
        assertTrue(r.ok && r.gen == 2L && r.alreadyExchanged && r.accountEmail == "a@b.example")
        assertFalse("email is not printed", r.toString().contains("a@b.example"))
        assertEquals(FoxExchangeOutcome.Unverified, FoxExchangeReply.parse("""{"ok":false,"error_code":"E_AUTH","detail":"session_unverified","instance":"00000000000000a1","gen":0}""").outcome())
        assertEquals("a***@b.example", FoxSignInUi.mask("a@b.example"))
        assertNull(FoxSignInUi.mask("nope"))
    }

    // ------------------------------------------------------------ release guard (static)

    private fun moduleDir(): File {
        var d: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        while (d != null) {
            File(d, "android/app/src/main/AndroidManifest.xml").takeIf { it.isFile }?.let { return File(d, "android/app") }
            File(d, "src/main/AndroidManifest.xml").takeIf { it.isFile && File(d, "build.gradle.kts").isFile }?.let { return d!! }
            d = d.parentFile
        }
        throw AssertionError("android/app not found above ${System.getProperty("user.dir")}")
    }

    @Test fun releaseCannotContainOrStartTheSignIn() {
        val m = moduleDir()
        // 1. policy: never in a non-debuggable build, whatever else is true
        assertEquals(FoxSignInPolicy.RELEASE_BUILD, FoxSignInPolicy.refusal(debuggable = false, foxEnabled = true, uiPresent = true))
        assertNull(FoxSignInPolicy.refusal(true, true, true))
        // 2. the Activity is declared ONLY in the debug manifest, not exported
        val mainManifest = File(m, "src/main/AndroidManifest.xml").readText()
        assertFalse(mainManifest.contains("FoxSignInActivity"))
        val dbg = File(m, "src/debug/AndroidManifest.xml").readText()
        val entry = dbg.substringAfter("com.chakcaad.aethone.fox.FoxSignInActivity").substringBefore("/>")
        assertTrue(entry.contains("android:exported=\"false\""))
        // 3. the class lives only in the debug source set
        assertTrue(File(m, "src/debug/kotlin/com/chakcaad/aethone/fox/signin/FoxSignInActivity.kt").isFile)
        val mainSrc = File(m, "src/main/kotlin").walk().filter { it.isFile && it.extension == "kt" }.toList()
        assertTrue(mainSrc.none { it.readText().contains("class FoxSignInActivity") })
        assertTrue("main code must not depend on androidx.webkit", mainSrc.none { it.readText().contains("import androidx.webkit") })
        // 4. androidx.webkit only as debugImplementation
        val gradle = File(m, "build.gradle.kts").readText()
        val webkitLines = gradle.lines().filter { it.contains("androidx.webkit") && !it.trim().startsWith("//") }
        assertEquals(1, webkitLines.size)
        assertTrue(webkitLines.single().trim().startsWith("debugImplementation("))
        // 5. WebView data excluded from backup (both rule files)
        for (f in listOf("backup_rules.xml", "data_extraction_rules.xml"))
            assertTrue(f, File(m, "src/main/res/xml/$f").readText().contains("path=\"app_webview\""))
    }

    @Test fun signInActivityHardeningIsInTheSource() {
        val src = File(moduleDir(), "src/debug/kotlin/com/chakcaad/aethone/fox/signin/FoxSignInActivity.kt").readText()
        val code = src.lines().filter { !it.trim().startsWith("//") }.joinToString("\n")
        assertFalse("no @JavascriptInterface bridge", code.contains("addJavascriptInterface") || code.contains("@JavascriptInterface"))
        assertFalse("no evaluateJavascript with page data", code.contains("evaluateJavascript"))
        assertTrue(code.contains("WebViewCompat.addWebMessageListener(w, JS_OBJECT, origin)"))
        assertTrue(code.contains("val origin = setOf(FoxSignInOrigin.ACCOUNTS)"))
        assertTrue(code.contains("sourceOrigin.toString(), isMainFrame"))
        assertTrue(code.contains("WebViewFeature.WEB_MESSAGE_LISTENER") && code.contains("WebViewFeature.DOCUMENT_START_SCRIPT"))
        assertTrue(code.contains("allowFileAccess = false") && code.contains("allowContentAccess = false"))
        assertTrue(code.contains("MIXED_CONTENT_NEVER_ALLOW"))
        assertTrue(code.contains("setWebContentsDebuggingEnabled(false)"))
        assertTrue(code.contains("FLAG_SECURE"))
        assertTrue(code.contains("onConsoleMessage(consoleMessage: ConsoleMessage?): Boolean = true"))
        assertTrue(code.contains("handler.cancel()"))
        assertFalse("no Firefox user agent", code.contains("userAgentString") || code.contains("Firefox/"))
        assertTrue("no built-in start URL", code.contains("val START_URL: String? = null"))
        assertFalse("no log of message data", Regex("""Log\.[a-z]\(""").containsMatchIn(code))
    }
}
