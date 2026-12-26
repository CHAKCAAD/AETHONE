package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson

/// M4 S2 — pure parser of the core's Status JSON (Start/Stop/Status/Refresh
/// replies; CORE-API-2 §4; api-1 replies are the subset without the api-2
/// fields). Strict on types (a known field with the wrong type ⇒ [parse]
/// returns null), lenient on unknown keys (ignored, so a newer core never
/// breaks an older app), missing fields ⇒ null (never a made-up zero: a
/// missing quota is "unknown", not "0 bytes left").
///
/// The Status reply carries no secret by contract; the parser still copies
/// only the listed fields, so even a misbehaving reply cannot smuggle a
/// token into this object or its toString().
data class FoxCoreStatus(
    val ok: Boolean,
    val state: String,
    val error: String? = null,
    val errorCode: String? = null,
    val engine: String? = null,
    val version: String? = null,
    val api: Int? = null,
    /// null on api-1 replies, which always mean direct ([effectiveMode]).
    val mode: String? = null,
    val listen: String? = null,
    val tcpOnly: Boolean? = null,
    val udp: Boolean? = null,
    val allowedTcpPorts: List<Int>? = null,
    val upstream: Upstream? = null,
    val quota: Quota? = null,
    val pass: Pass? = null,
    val lastError: ErrorInfo? = null,
    val credentialSeq: Long? = null,
) {
    data class Upstream(val kind: String, val transport: String, val server: String?, val country: String?, val accepting: Boolean?)

    /// limitBytes/remainingBytes are null when unknown or unlimited.
    data class Quota(val known: Boolean, val unlimited: Boolean, val limitBytes: Long?, val remainingBytes: Long?, val resetAt: String?)

    data class Pass(val expiresAt: String?, val expiresInS: Long?)

    data class ErrorInfo(val code: String, val detail: String?, val message: String?, val at: String?)

    val effectiveMode: String get() = mode ?: MODE_DIRECT
    val isGuardian: Boolean get() = effectiveMode == MODE_GUARDIAN
    val running: Boolean get() = state == STATE_RUNNING

    /// Port of [listen] when it is 127.0.0.1:N (1..65535), else null.
    fun listenPort(): Int? {
        val l = listen ?: return null
        if (!l.startsWith("127.0.0.1:")) return null
        return l.substringAfter("127.0.0.1:").toIntOrNull()?.takeIf { it in 1..65535 }
    }

    /// The core holds a refresh token newer than the one the app stored with
    /// [storedSeq] ⇒ call FoxTakeCredential (§4 credential_seq).
    fun credentialRotatedSince(storedSeq: Long?): Boolean {
        val s = credentialSeq ?: return false
        return s > 0 && s != storedSeq
    }

    /// The failure class of this reply (null = not a failure / unknown code).
    fun failure(): FoxFailure? = (errorCode ?: if (!ok) lastError?.code else null)?.let { FoxFailurePolicy.classifyCode(it) }

    companion object {
        const val MODE_DIRECT = "direct"
        const val MODE_GUARDIAN = "guardian"
        const val STATE_STOPPED = "stopped"
        const val STATE_STARTING = "starting"
        const val STATE_RUNNING = "running"

        private class Bad : Exception()

        private fun bad(): Nothing = throw Bad()

        private inline fun <reified T> Map<*, *>.opt(k: String): T? {
            if (!containsKey(k)) return null
            val v = this[k] ?: return null
            return v as? T ?: bad()
        }

        private inline fun <reified T> Map<*, *>.req(k: String): T = opt<T>(k) ?: bad()

        private fun Map<*, *>.int(k: String): Int? = opt<Long>(k)?.let { if (it in Int.MIN_VALUE..Int.MAX_VALUE) it.toInt() else bad() }

        fun parse(json: String?): FoxCoreStatus? {
            if (json == null || json.length > 64 * 1024) return null
            val m = try {
                MiniJson.parse(json, 6) as? Map<*, *>
            } catch (_: Exception) {
                null
            } ?: return null
            return try {
                FoxCoreStatus(
                    ok = m.req("ok"),
                    state = m.req("state"),
                    error = m.opt("error"),
                    errorCode = m.opt("error_code"),
                    engine = m.opt("engine"),
                    version = m.opt("version"),
                    api = m.int("api"),
                    mode = m.opt("mode"),
                    listen = m.opt("listen"),
                    tcpOnly = m.opt("tcp_only"),
                    udp = m.opt("udp"),
                    allowedTcpPorts = m.opt<List<*>>("allowed_tcp_ports")?.map { p -> (p as? Long)?.takeIf { it in 1..65535 }?.toInt() ?: bad() },
                    upstream = m.opt<Map<*, *>>("upstream")?.let { u ->
                        Upstream(u.req("kind"), u.req("transport"), u.opt("server"), u.opt("country"), u.opt("accepting"))
                    },
                    quota = m.opt<Map<*, *>>("quota")?.let { q ->
                        Quota(q.req("known"), q.opt("unlimited") ?: false, q.opt("limit_bytes"), q.opt("remaining_bytes"), q.opt("reset_at"))
                    },
                    pass = m.opt<Map<*, *>>("pass")?.let { p -> Pass(p.opt("expires_at"), p.opt("expires_in_s")) },
                    lastError = m.opt<Map<*, *>>("last_error")?.let { e -> ErrorInfo(e.req("code"), e.opt("detail"), e.opt("message"), e.opt("at")) },
                    credentialSeq = m.opt("credential_seq"),
                )
            } catch (_: Bad) {
                null
            } catch (_: ClassCastException) {
                null
            }
        }
    }
}

/// FoxTakeCredential reply (CORE-API-2 §7) — the ONLY reply with a secret.
/// toString() is redacted; the token is reachable only through
/// [refreshToken] for the one caller that seals it into the vault.
class FoxTakenCredential private constructor(
    val ok: Boolean,
    val seq: Long?,
    val refreshToken: String?,
    /// "<E_CODE>: message" when !ok; never contains the token.
    val error: String?,
) {
    override fun toString() = if (ok) "FoxTakenCredential(ok, seq=$seq, refresh_token=<redacted>)" else "FoxTakenCredential(failed, seq=$seq, error=$error)"

    companion object {
        fun failed(error: String, seq: Long? = null) = FoxTakenCredential(false, seq, null, error)

        fun parse(json: String?): FoxTakenCredential {
            val m = try {
                json?.let { MiniJson.parse(it, 2) as? Map<*, *> }
            } catch (_: Exception) {
                null
            } ?: return failed("${FoxFailurePolicy.E_IPC}: take-credential reply is not a JSON object")
            val seq = m["seq"] as? Long
            if (m["ok"] == true) {
                val t = m["refresh_token"] as? String
                if (!FoxConfigRules.validToken(t)) return failed("${FoxFailurePolicy.E_IPC}: take-credential reply has no well-formed token", seq)
                return FoxTakenCredential(true, seq, t, null)
            }
            val code = (m["error_code"] as? String)?.takeIf { it.startsWith("E_") && it.length <= 32 } ?: FoxFailurePolicy.E_IPC
            // the core redacts its own messages; scrub again anyway
            val msg = FoxRedact.text(m["error"] as? String ?: "failed", listOf(m["refresh_token"] as? String))!!.take(300)
            return failed("$code: $msg", seq)
        }
    }
}
