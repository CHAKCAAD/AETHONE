package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson

// M4.6 — AETHONE browser sign-in, bridge gate (pure Kotlin, no Android types).
//
// Provenance: independent AETHONE implementation written from the BEHAVIOUR of
// Mozilla's public WebChannel protocol (mozilla/fxa packages/fxa-settings
// src/lib/channels/firefox.ts, MPL-2.0; Firefox toolkit/modules/WebChannel.sys.mjs
// and services/fxaccounts/FxAccountsWebChannel.sys.mjs, MPL-2.0) and from the
// observed behaviour of the Arman VPN client's browser sign-in (GPL-3.0,
// armanlife/arman-vpn-client @ dd90ff99, app/lib/ui/browser_signin.dart), which
// was READ for behaviour only. No source text of either was copied; names,
// structure and the security rules below (origin + main-frame check, size cap,
// channel id check, attempt binding, key-material discard, can_link email
// check, refusal of oauth_login) are AETHONE's own and go beyond the reference.
// See docs/M4.6-ARMAN-ANALYSIS.md §6 (GPL-3.0 assessment).
//
// NOT WIRED: no WebView, no Activity and no channel calls this yet; Fox stays
// behind FoxFeature (default OFF, refused in release builds). The real flow
// against accounts.firefox.com is NOT TESTED by rule (no Mozilla traffic).

/// The only page allowed to speak the account WebChannel to AETHONE.
object FoxSignInOrigin {
    const val ACCOUNTS = "https://accounts.firefox.com"

    /// Firefox checks the sending principal against identity.fxaccounts.remote.root;
    /// AETHONE's equivalent: the origin the WebView reports for the message
    /// (androidx.webkit WebMessageListener sourceOrigin) must be exactly
    /// ACCOUNTS, and the message must come from the main frame. Android's JS
    /// bridge is visible to every frame, so this check lives in native code,
    /// never in page JavaScript.
    fun trusted(origin: String?, isMainFrame: Boolean): Boolean =
        isMainFrame && origin != null && origin.trimEnd('/') == ACCOUNTS
}

/// Where a navigation inside the sign-in WebView may go.
object FoxSignInNavigation {
    enum class Decision { ALLOW, OPEN_EXTERNALLY, BLOCK }

    /// Third-party identity providers ("Continue with Google/Apple"). Off by
    /// default: those pages would put a Google/Apple password into an
    /// app-controlled WebView too (RFC 8252 §8.12 concern doubled). Owner decision.
    val thirdPartyIdpHosts = setOf("accounts.google.com", "appleid.apple.com")

    fun decide(url: String, allowThirdPartyIdp: Boolean = false): Decision {
        val u = url.trim()
        if (!u.startsWith("https://", ignoreCase = true)) return Decision.BLOCK // http:, javascript:, data:, file:, intent:
        val rest = u.substring(8)
        val authority = rest.substringBefore('/').substringBefore('?').substringBefore('#')
        if (authority.contains('@')) return Decision.BLOCK // userinfo tricks
        val host = authority.substringBefore(':').lowercase()
        val port = authority.substringAfter(':', "")
        if (port.isNotEmpty() && port != "443") return Decision.BLOCK
        if (host == "accounts.firefox.com") return Decision.ALLOW
        if (allowThirdPartyIdp && host in thirdPartyIdpHosts) return Decision.ALLOW
        // Help/legal links and everything else: the system browser, never this WebView.
        return Decision.OPEN_EXTERNALLY
    }
}

/// A session the page reported. toString never prints the token.
class FoxCapturedSession(
    val attemptId: Long,
    val sessionToken: String,
    val uid: String?,
    val email: String?,
    val verified: Boolean,
    /// The page also carried Sync key material (keyFetchToken/unwrapBKey),
    /// which the gate dropped without keeping it. Audit signal only.
    val keyMaterialDropped: Boolean,
) {
    override fun toString() =
        "FoxCapturedSession(attempt=$attemptId, uid=${uid?.take(4)}…, verified=$verified, keyMaterialDropped=$keyMaterialDropped, token=[redacted])"
}

/// One sign-in attempt's WebChannel endpoint. Thread-safe.
class FoxWebChannelGate(
    val attemptId: Long,
    /// Set for "sign in again" of a known account: the page may only link
    /// this email (case-insensitive). null = any account (first sign-in).
    private val expectedEmail: String? = null,
) {
    sealed class Result {
        /// Post [json] back to the page (as the detail of a
        /// WebChannelMessageToContent event). Never built by string
        /// concatenation into JavaScript.
        data class Reply(val json: String) : Result()
        data class Captured(val session: FoxCapturedSession, val supersedes: Boolean) : Result()
        data class Ignored(val reason: String) : Result()
        data class Rejected(val reason: String) : Result()
    }

    companion object {
        const val CHANNEL_ID = "account_updates"
        const val MAX_MESSAGE_CHARS = 64 * 1024
        private val TOKEN = Regex("^[0-9a-f]{64}$")
        private val UID = Regex("^[0-9a-f]{32}$")
        private val KEY_FIELDS = setOf("keyFetchToken", "unwrapBKey", "kB")
    }

    private var closed = false
    private var lastToken: String? = null
    /// M4.6.1: every session token this attempt already saw. A token that
    /// was superseded can never come back (replayed / out-of-order message).
    private val seen = HashSet<String>()

    @Synchronized
    fun close() {
        closed = true
        lastToken = null
        seen.clear()
    }

    @Synchronized
    fun isClosed() = closed

    /// [raw] is the message string the injected listener forwarded;
    /// [origin]/[isMainFrame] come from the WebView, not from the page.
    @Synchronized
    fun handle(origin: String?, isMainFrame: Boolean, raw: String?): Result {
        if (closed) return Result.Rejected("closed")
        if (!FoxSignInOrigin.trusted(origin, isMainFrame)) return Result.Rejected("untrusted_sender")
        if (raw == null || raw.length > MAX_MESSAGE_CHARS) return Result.Rejected("size")
        val outer = try { MiniJson.parse(raw, 16) } catch (e: Exception) { return Result.Rejected("malformed") }
        // The page sends the detail as a JSON string (desktop/Android) or as an object.
        val detail = when (outer) {
            is String -> try { MiniJson.parse(outer, 16) } catch (e: Exception) { return Result.Rejected("malformed") }
            else -> outer
        } as? Map<*, *> ?: return Result.Rejected("malformed")
        if (detail["id"] != CHANNEL_ID) return Result.Ignored("other_channel")
        val message = detail["message"] as? Map<*, *> ?: return Result.Rejected("malformed")
        val command = message["command"] as? String ?: return Result.Rejected("malformed")
        val messageId = message["messageId"]
        if (messageId != null && messageId !is String && messageId !is Number) return Result.Rejected("malformed")
        val data = message["data"] as? Map<*, *>
        return when (command) {
            "fxaccounts:fxa_status" -> reply(command, messageId, mapOf(
                // No browser user, no Sync engines: AETHONE is not a browser.
                "capabilities" to mapOf("engines" to emptyList<String>()),
                "signedInUser" to null,
            ))
            "fxaccounts:can_link_account" -> {
                val email = data?.get("email") as? String
                val ok = expectedEmail == null || (email != null && email.equals(expectedEmail, ignoreCase = true))
                reply(command, messageId, mapOf("ok" to ok))
            }
            "fxaccounts:login" -> login(data)
            // The OAuth-code variant needs a registered redirect and a code
            // exchange with Firefox's client; AETHONE does not take it (design §4).
            "fxaccounts:oauth_login" -> Result.Rejected("oauth_login_unsupported")
            "fxaccounts:loaded" -> Result.Ignored("loaded")
            else -> Result.Ignored("unknown_command")
        }
    }

    private fun reply(command: String, messageId: Any?, data: Map<String, Any?>): Result {
        val msg = linkedMapOf<String, Any?>("command" to command, "data" to data)
        if (messageId != null) msg["messageId"] = messageId
        return Result.Reply(MiniJson.write(mapOf("id" to CHANNEL_ID, "message" to msg)))
    }

    private fun login(data: Map<*, *>?): Result {
        if (data == null) return Result.Rejected("malformed")
        val token = data["sessionToken"] as? String ?: return Result.Rejected("no_session")
        if (!TOKEN.matches(token)) return Result.Rejected("bad_session")
        val uid = (data["uid"] as? String)?.takeIf { UID.matches(it) }
        if (data["uid"] != null && uid == null) return Result.Rejected("bad_uid")
        val email = (data["email"] as? String)?.takeIf { it.length in 3..320 && '@' in it }
        if (expectedEmail != null && (email == null || !email.equals(expectedEmail, ignoreCase = true))) {
            return Result.Rejected("account_mismatch")
        }
        val dropped = data.keys.any { it in KEY_FIELDS }
        if (token == lastToken) return Result.Ignored("duplicate")
        if (token in seen) return Result.Rejected("replayed_session")
        val supersedes = lastToken != null
        lastToken = token
        seen += token
        return Result.Captured(
            FoxCapturedSession(attemptId, token, uid, email, data["verified"] == true, dropped),
            supersedes,
        )
    }
}
