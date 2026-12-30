package com.chakcaad.aethone.fox

// M4.6.1 — AETHONE's native Fox sign-in screen. DEBUG SOURCE SET ONLY: this
// class, its manifest entry (src/debug/AndroidManifest.xml) and androidx.webkit
// (debugImplementation) do not exist in a release APK (FoxSignInSecurityTest.releaseCannotContainOrStartTheSignIn).
// Kept in a sub-directory so the Gradle-less JVM runner (scripts/fox-jvm-tests.sh,
// which compiles against android.jar only) does not try to compile it;
// scripts/fox-signin-compile-check.sh compiles it against androidx.webkit.
//
// AETHONE-original (AGPL-3.0). Written from Android/androidx.webkit public API
// docs and Mozilla's public WebChannel protocol description; nothing copied
// from Arman (which uses webview_flutter + a JS channel without origin checks).
//
// Security design (docs/M4.6.1-AUTH-INTEGRATION.md §3):
//  * the page→app bridge is WebViewCompat.addWebMessageListener with ONE exact
//    allowed origin; the origin and isMainFrame the controller checks come
//    from the WebView framework (onPostMessage args), never from the page;
//    @JavascriptInterface (visible to every frame, no origin) is never used;
//  * the bridge script is injected with addDocumentStartJavaScript for that
//    origin only; replies go back through JavaScriptReplyProxy.postMessage
//    (no evaluateJavascript with page data);
//  * fail closed: no WEB_MESSAGE_LISTENER / DOCUMENT_START_SCRIPT → no sign-in;
//  * navigation allow-list (FoxSignInNavigation) on every navigation incl.
//    redirects, re-checked in onPageStarted; other links → system browser,
//    only on a user gesture; redirects off the allow-list → blocked;
//  * isolated WebView profile when MULTI_PROFILE exists, else the default
//    profile is wiped before and after (the main process has no other WebView);
//    app_webview is excluded from backup; FLAG_SECURE; no autofill; no file /
//    content access; mixed content never; Safe Browsing on; no popups; no
//    WebView debugging; page console swallowed (never to logcat);
//  * NO Firefox user-agent and NO built-in start URL: presenting AETHONE as
//    Firefox / Firefox Sync needs Mozilla's authorization (owner decision P1″).
//    With START_URL null the screen explains that and ends — so even a debug
//    build cannot send a request to accounts.firefox.com by accident.

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.View
import android.view.WindowManager
import android.webkit.ConsoleMessage
import android.webkit.CookieManager
import android.webkit.PermissionRequest
import android.webkit.SslErrorHandler
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.webkit.ProfileStore
import androidx.webkit.ScriptHandler
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import kotlin.concurrent.thread

class FoxSignInActivity : Activity() {
    companion object {
        /// The page the screen opens. null BY DESIGN until the owner decides
        /// P1″ and Mozilla authorizes the integration (no Firefox context, no
        /// Firefox UA without it). Must be on the FoxSignInNavigation allow-list.
        val START_URL: String? = null
        const val PROFILE = "aethone-fox-signin"
        const val JS_OBJECT = "aethoneFxa"

        /// Page ↔ app bridge, injected ONLY into https://accounts.firefox.com
        /// frames (addDocumentStartJavaScript allowed-origin rule). Forwards
        /// the page's WebChannel events verbatim; trust decisions are native.
        const val BRIDGE_JS = """(function () {
  'use strict';
  var b = window.$JS_OBJECT;
  if (!b || window.top !== window) { return; }
  window.addEventListener('WebChannelMessageToChrome', function (e) {
    try { b.postMessage(typeof e.detail === 'string' ? e.detail : JSON.stringify(e.detail)); } catch (x) {}
  }, true);
  b.addEventListener('message', function (m) {
    try { window.dispatchEvent(new CustomEvent('WebChannelMessageToContent', { detail: JSON.parse(m.data) })); } catch (x) {}
  });
})();"""

        fun webViewSupported(): Boolean =
            WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) &&
                WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)
    }

    private lateinit var status: TextView
    private var web: WebView? = null
    private var script: ScriptHandler? = null
    private var controller: FoxSignInController? = null
    @Volatile private var attempt = 0L
    private var isolatedProfile = false
    private val onUi: (FoxSignInUi) -> Unit = { ui -> runOnUiThread { render(ui) } }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        val root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(Color.WHITE) }
        root.addView(TextView(this).apply { text = "Fox · Experimental — sign in to your Mozilla account"; textSize = 18f; setPadding(32, 32, 32, 8) })
        status = TextView(this).apply { textSize = 14f; setPadding(32, 0, 32, 16) }
        root.addView(status)
        root.addView(Button(this).apply { text = "Cancel"; setOnClickListener { cancelAndFinish() } })
        setContentView(root)

        val owner = FoxEngineOwner.get(applicationContext)
        owner.signInPolicy()?.let { return refuse("Not available in this build ($it).") }
        if (!webViewSupported()) return refuse("This device's WebView is too old for a safe sign-in (needs WebMessageListener). Update Android System WebView.")
        val url = START_URL ?: return refuse("Sign-in page not configured: using Mozilla's sign-in inside AETHONE needs the owner's decision and Mozilla's authorization.")
        if (FoxSignInNavigation.decide(url) != FoxSignInNavigation.Decision.ALLOW) return refuse("Start page not allowed.")

        val c = owner.signInController().also { controller = it }
        c.addListener(onUi)
        status.text = "Preparing…"
        thread(name = "fox-signin-begin", isDaemon = true) {
            val ui = c.begin(null) // blocking IPC (status) off the UI thread
            runOnUiThread {
                if (ui.state != FoxSignInUi.PAGE) { render(ui); return@runOnUiThread }
                attempt = ui.attempt
                val w = buildWebView()
                root.addView(w, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))
                w.loadUrl(url)
            }
        }
    }

    private fun refuse(why: String) {
        status.text = why
    }

    private fun wipeWebData() {
        if (isolatedProfile) {
            val p = ProfileStore.getInstance().getProfile(PROFILE)
            p?.cookieManager?.removeAllCookies(null)
            p?.webStorage?.deleteAllData()
        } else {
            CookieManager.getInstance().removeAllCookies(null)
            CookieManager.getInstance().flush()
            WebStorage.getInstance().deleteAllData()
        }
    }

    private fun buildWebView(): WebView {
        WebView.setWebContentsDebuggingEnabled(false)
        val w = WebView(this)
        if (WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) {
            ProfileStore.getInstance().getOrCreateProfile(PROFILE)
            WebViewCompat.setProfile(w, PROFILE)
            isolatedProfile = true
        }
        wipeWebData()
        if (Build.VERSION.SDK_INT >= 26) w.importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        w.settings.apply {
            javaScriptEnabled = true // the bridge only exists for the allowed origin
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            setSupportMultipleWindows(false)
            javaScriptCanOpenWindowsAutomatically = false
            setGeolocationEnabled(false)
            if (Build.VERSION.SDK_INT >= 26) safeBrowsingEnabled = true
            // user agent left as the WebView's own: AETHONE does not claim to be Firefox
        }
        val origin = setOf(FoxSignInOrigin.ACCOUNTS)
        WebViewCompat.addWebMessageListener(w, JS_OBJECT, origin) { _, message, sourceOrigin, isMainFrame, reply ->
            // sourceOrigin and isMainFrame come from the WebView framework, not the page
            val r = controller?.onPageMessage(attempt, sourceOrigin.toString(), isMainFrame, message.data)
            if (r != null) reply.postMessage(r)
        }
        script = WebViewCompat.addDocumentStartJavaScript(w, BRIDGE_JS, origin)
        w.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val u = request.url.toString()
                return when (FoxSignInNavigation.decide(u)) {
                    FoxSignInNavigation.Decision.ALLOW -> false
                    FoxSignInNavigation.Decision.OPEN_EXTERNALLY -> {
                        if (request.isForMainFrame && request.hasGesture() && !request.isRedirect) {
                            runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(u)).addCategory(Intent.CATEGORY_BROWSABLE)) }
                        }
                        true
                    }
                    FoxSignInNavigation.Decision.BLOCK -> true
                }
            }

            override fun onPageStarted(view: WebView, url: String?, favicon: android.graphics.Bitmap?) {
                // defence in depth (POST redirects, initial loads): anything off the list ends the attempt
                if (url != null && url != "about:blank" && FoxSignInNavigation.decide(url) != FoxSignInNavigation.Decision.ALLOW) {
                    view.stopLoading()
                    cancelAndFinish()
                }
            }

            override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, error: android.net.http.SslError) {
                handler.cancel()
                cancelAndFinish()
            }
        }
        w.webChromeClient = object : WebChromeClient() {
            override fun onConsoleMessage(consoleMessage: ConsoleMessage?): Boolean = true // never to logcat
            override fun onPermissionRequest(request: PermissionRequest) = request.deny()
            override fun onCreateWindow(view: WebView?, isDialog: Boolean, isUserGesture: Boolean, resultMsg: android.os.Message?): Boolean = false
        }
        web = w
        return w
    }

    private fun render(ui: FoxSignInUi) {
        status.text = when (ui.state) {
            FoxSignInUi.PAGE -> "Sign in on Mozilla's page below."
            FoxSignInUi.VERIFICATION_PENDING -> "Waiting for you to confirm the sign-in (code from your email or authenticator)…"
            FoxSignInUi.CONFIRMING -> "Confirming the sign-in…"
            FoxSignInUi.FINISHING -> "Saving your sign-in securely…"
            FoxSignInUi.DONE -> "Signed in${ui.accountHint?.let { " as $it" } ?: ""}. Fox is NOT connected yet — start it from the app."
            FoxSignInUi.REFUSED -> "Sign-in not available (${ui.reason})."
            FoxSignInUi.CANCELLED -> "Sign-in cancelled."
            FoxSignInUi.TIMED_OUT -> "Sign-in timed out."
            FoxSignInUi.INTERRUPTED -> "The previous sign-in was interrupted. Please sign in again."
            else -> "Sign-in failed (${ui.reason})." + if (ui.retryable) " You can retry." else ""
        }
        if (ui.terminal && ui.attempt == attempt && attempt != 0L) web?.let { it.postDelayed({ finish() }, 1500) }
    }

    private fun cancelAndFinish() {
        val c = controller
        val id = attempt
        if (c != null && id != 0L) thread(isDaemon = true) { c.cancel(id) }
        finish()
    }

    @Deprecated("platform back")
    override fun onBackPressed() = cancelAndFinish()

    override fun onDestroy() {
        controller?.let { c ->
            val id = attempt
            if (id != 0L && !c.ui().terminal) thread(isDaemon = true) { c.cancel(id) }
        }
        script?.remove()
        web?.let { w ->
            runCatching { WebViewCompat.removeWebMessageListener(w, JS_OBJECT) }
            w.stopLoading()
            w.destroy()
        }
        web = null
        runCatching { wipeWebData() }
        super.onDestroy()
    }
}
