package com.chakcaad.aethone.fox

import com.chakcaad.aethone.fox.vault.FoxCredentialPort
import com.chakcaad.aethone.shield.MiniJson

// M4.6.1 — the app side of CORE-API-2 rev 2.2 §10 (FoxExchangeSession) and
// rev 2.3 DRAFT §11 (FoxEndSession, account_email, idempotent exchange).
// Pure Kotlin. AETHONE-original (AGPL-3.0); nothing copied from Arman.
//
// Release status: the pinned, released core (v0.2.0-guardian.1, rev 2.1)
// advertises neither `session_exchange` nor `session_end`; every call here is
// refused locally with E_UNSUPPORTED before anything reaches :fox (FoxLink,
// FoxNative guards). The rev 2.3 draft core exists only on the LOCAL fox-core
// branch m4.6.1-auth; nothing in any build selects it.

/// FoxExchangeSession request. Holds the session token: toString redacts,
/// never log [toJson].
class FoxExchangeRequest(
    val sessionToken: String,
    /// 0 = one status check (the app polls; keeps every call short so a page
    /// close never waits behind a long blocking exchange).
    val waitMs: Int = 0,
    /// Two-phase sign-in: false — the app ends the session itself after its
    /// vault commit + ACK (FoxEndSession).
    val destroySession: Boolean = false,
    /// Control-plane resolvers (as guardian.dns); null = the core's default.
    val dns: List<String>? = null,
    val dnsSystemFallback: Boolean = false,
) {
    init {
        require(SESSION_TOKEN.matches(sessionToken)) { "session token shape" }
        require(waitMs in 0..MAX_WAIT_MS) { "wait_ms range" }
    }

    fun toJson(): String = MiniJson.write(linkedMapOf<String, Any?>(
        "session_token" to sessionToken,
        "wait_ms" to waitMs,
        "destroy_session" to destroySession,
    ).apply {
        if (dns != null) put("dns", dns)
        if (dnsSystemFallback) put("dns_system_fallback", true)
    })

    override fun toString() = "FoxExchangeRequest(wait_ms=$waitMs, destroy_session=$destroySession, session_token=<redacted>)"

    companion object {
        val SESSION_TOKEN = Regex("^[0-9a-f]{64}$")
        const val MAX_WAIT_MS = 900_000
        val KEYS = setOf("session_token", "wait_ms", "destroy_session", "dns", "dns_system_fallback")

        /// :fox-side shape check ([FoxIpc.validate]); reasons name fields only, never values.
        fun problem(m: Map<*, *>): String? {
            if (m.keys.any { it !in KEYS }) return "unknown exchange key"
            val t = m["session_token"] as? String ?: return "exchange.session_token"
            if (!SESSION_TOKEN.matches(t)) return "exchange.session_token shape"
            if (m.containsKey("wait_ms")) {
                val w = m["wait_ms"] as? Long ?: return "exchange.wait_ms"
                if (w < 0 || w > MAX_WAIT_MS) return "exchange.wait_ms range"
            }
            if (m.containsKey("destroy_session") && m["destroy_session"] !is Boolean) return "exchange.destroy_session"
            if (m.containsKey("dns_system_fallback") && m["dns_system_fallback"] !is Boolean) return "exchange.dns_system_fallback"
            if (m.containsKey("dns")) {
                val l = m["dns"] as? List<*> ?: return "exchange.dns"
                if (l.size > 8 || l.any { it !is String || it.length > 256 }) return "exchange.dns entries"
            }
            return null
        }
    }
}

/// FoxEndSession request (rev 2.3 draft). Holds the session token.
class FoxEndSessionRequest(val sessionToken: String) {
    init { require(FoxExchangeRequest.SESSION_TOKEN.matches(sessionToken)) { "session token shape" } }
    fun toJson(): String = MiniJson.write(mapOf("session_token" to sessionToken))
    override fun toString() = "FoxEndSessionRequest(session_token=<redacted>)"

    companion object {
        fun problem(m: Map<*, *>): String? {
            if (m.keys.any { it != "session_token" }) return "unknown end-session key"
            val t = m["session_token"] as? String ?: return "end.session_token"
            return if (FoxExchangeRequest.SESSION_TOKEN.matches(t)) null else "end.session_token shape"
        }
    }
}

/// FoxExchangeSession reply. Never carries a secret (the core redacts its
/// error text; the refresh token is only ever in a TAKE reply).
data class FoxExchangeReply(
    val ok: Boolean,
    val instance: String?,
    val gen: Long,
    val unacked: Boolean,
    val held: Boolean,
    val verified: Boolean,
    val sessionDestroyed: Boolean,
    /// rev 2.3 draft: the email FxA's own status answer names for the
    /// session's account. Personal data: never logged, masked for Dart.
    val accountEmail: String?,
    val alreadyExchanged: Boolean,
    val errorCode: String?,
    val detail: String?,
) {
    fun outcome(): FoxExchangeOutcome = FoxExchangeOutcome.classify(ok, instance, gen, errorCode, detail)

    override fun toString() = "FoxExchangeReply(ok=$ok, instance=$instance, gen=$gen, unacked=$unacked, held=$held, verified=$verified, destroyed=$sessionDestroyed, already=$alreadyExchanged, email=${if (accountEmail == null) "none" else "<present>"}, code=$errorCode, detail=$detail)"

    companion object {
        fun failed(error: String): FoxExchangeReply {
            val code = error.substringBefore(':').takeIf { it.startsWith("E_") && it.length <= 32 } ?: FoxFailurePolicy.E_IPC
            return FoxExchangeReply(false, null, 0, false, false, false, false, null, false, code, null)
        }

        /// Anything malformed is a failure (E_IPC), never a success.
        fun parse(json: String?): FoxExchangeReply {
            val m = try {
                json?.takeIf { it.length <= 16_384 }?.let { MiniJson.parse(it, 2) as? Map<*, *> }
            } catch (_: Exception) {
                null
            } ?: return failed("${FoxFailurePolicy.E_IPC}: malformed exchange reply")
            val ok = m["ok"] == true
            val instance = (m["instance"] as? String)?.takeIf { FoxCoreStatus.validInstance(it) }
            val gen = (m["gen"] as? Long) ?: 0L
            val email = (m["account_email"] as? String)?.takeIf { it.length in 3..320 && '@' in it }
            val code = (m["error_code"] as? String)?.takeIf { it.startsWith("E_") && it.length <= 32 }
            val detail = (m["detail"] as? String)?.takeIf { it.length <= 64 && it.all { c -> c.isLetterOrDigit() || c == '_' } }
            if (ok && (instance == null || gen < 1)) return failed("${FoxFailurePolicy.E_IPC}: exchange reply without instance/gen")
            return FoxExchangeReply(ok, instance, gen, m["unacked"] == true, m["held"] == true, m["verified"] == true,
                m["session_destroyed"] == true, email, m["already_exchanged"] == true, if (ok) null else (code ?: FoxFailurePolicy.E_IPC), detail)
        }
    }
}

data class FoxEndSessionReply(val ok: Boolean, val sessionDestroyed: Boolean, val errorCode: String?, val detail: String?) {
    companion object {
        fun failed(error: String) = FoxEndSessionReply(false, false,
            error.substringBefore(':').takeIf { it.startsWith("E_") && it.length <= 32 } ?: FoxFailurePolicy.E_IPC, null)

        fun parse(json: String?): FoxEndSessionReply {
            val m = try {
                json?.takeIf { it.length <= 4096 }?.let { MiniJson.parse(it, 2) as? Map<*, *> }
            } catch (_: Exception) {
                null
            } ?: return failed("${FoxFailurePolicy.E_IPC}: malformed end-session reply")
            val ok = m["ok"] == true
            return FoxEndSessionReply(ok, ok && m["session_destroyed"] == true,
                if (ok) null else ((m["error_code"] as? String)?.takeIf { it.startsWith("E_") && it.length <= 32 } ?: FoxFailurePolicy.E_IPC),
                (m["detail"] as? String)?.takeIf { it.length <= 64 })
        }
    }
}

/// What the sign-in controller needs from the core: the §9 TAKE/ACK port plus
/// the §10/§11 calls. Production: [FoxCoreClient] (main process → :fox over
/// the Messenger link). Tests: a scripted fake core with request records.
interface FoxSignInCore : FoxCredentialPort {
    /// A fresh STATUS of the loaded core (loads it if needed); null = no core
    /// reachable. Used for capabilities, instance and the credential block.
    fun status(): FoxCoreStatus?

    fun exchangeSession(req: FoxExchangeRequest): FoxExchangeReply

    fun endSession(req: FoxEndSessionRequest): FoxEndSessionReply
}
