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
    /// CORE-API-2 rev 2.1 (§9.4): the core instance (16 lowercase hex) of
    /// the process that answered; null on 2.0/api-1 replies or when malformed.
    val instance: String? = null,
    /// §9.1: runtime-discovered capabilities (e.g. "credential_ack").
    val capabilities: List<String>? = null,
    /// §9.4 `credential` block (rev 2.1 only).
    val credential: CredentialInfo? = null,
) {
    /// §9.4 — never carries a token.
    data class CredentialInfo(val held: Boolean, val gen: Long, val ackedGen: Long, val unacked: Boolean, val rotationDeferred: Boolean)

    /// The core implements TAKE/ACK (§9.5/§9.6) and `guardian.credential_ack`.
    val supportsCredentialAck: Boolean get() = capabilities?.contains(CAP_CREDENTIAL_ACK) == true

    /// M4.6.1: the core can run the browser sign-in exchange the way the app
    /// uses it — rev 2.2 FoxExchangeSession AND rev 2.3-draft FoxEndSession
    /// (two-phase: session kept until vault commit + ACK) AND rev 2.1 ACK.
    /// The released, pinned core (v0.2.0-guardian.1, rev 2.1) has none of
    /// the first two: the sign-in is refused (E_UNSUPPORTED) with it.
    val supportsBrowserSignIn: Boolean
        get() = capabilities?.let { it.contains(CAP_SESSION_EXCHANGE) && it.contains(CAP_SESSION_END) && it.contains(CAP_CREDENTIAL_ACK) } == true

    /// [instance] as the vault's 8-byte coreInstance (§9.2), null when absent.
    fun instanceId(): Long? = instance?.let { instanceIdOf(it) }

    /// §9.8 step 1: TAKE → persist → ACK is due (an unacked newest token).
    val credentialUnacked: Boolean get() = credential?.let { it.held && it.unacked } == true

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
        /// §9.1 capability name of the durable credential contract (rev 2.1).
        const val CAP_CREDENTIAL_ACK = "credential_ack"
        /// CORE-API-2 rev 2.2 §10 (fox-core m4.6-session-exchange, unreleased).
        const val CAP_SESSION_EXCHANGE = "session_exchange"
        /// CORE-API-2 rev 2.3 DRAFT §11 (fox-core m4.6.1-auth, LOCAL only).
        const val CAP_SESSION_END = "session_end"

        /// §9.2: exactly 16 lowercase hex chars.
        fun validInstance(s: String?): Boolean = s != null && s.length == 16 && s.all { it in '0'..'9' || it in 'a'..'f' }

        /// §9.2: `Long.parseUnsignedLong(instance, 16)`; null when malformed.
        fun instanceIdOf(s: String): Long? = if (validInstance(s)) java.lang.Long.parseUnsignedLong(s, 16) else null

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
                    instance = m.opt<String>("instance")?.takeIf { validInstance(it) },
                    capabilities = m.opt<List<*>>("capabilities")?.map { it as? String ?: bad() },
                    credential = m.opt<Map<*, *>>("credential")?.let { c ->
                        CredentialInfo(
                            held = c.req("held"),
                            gen = c.req<Long>("gen").also { if (it < 0) bad() },
                            ackedGen = c.opt<Long>("acked_gen")?.also { if (it < 0) bad() } ?: 0L,
                            unacked = c.req("unacked"),
                            rotationDeferred = c.opt("rotation_deferred") ?: false,
                        )
                    },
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
    /// Rev 2.1 (§9.5): the same atomic snapshot as the token — the pair an
    /// ACK must name. Null on a 2.0 core.
    val instance: String? = null,
    val gen: Long? = null,
    /// §9.5 `acked`: the core already counts this gen as acknowledged.
    val acked: Boolean? = null,
) {
    override fun toString() = if (ok) "FoxTakenCredential(ok, seq=$seq, instance=$instance, gen=$gen, acked=$acked, refresh_token=<redacted>)" else "FoxTakenCredential(failed, seq=$seq, instance=$instance, gen=$gen, error=$error)"

    /// [instance] as the vault's coreInstance (§9.2), null when absent.
    fun instanceId(): Long? = instance?.let { FoxCoreStatus.instanceIdOf(it) }

    companion object {
        fun failed(error: String, seq: Long? = null, instance: String? = null, gen: Long? = null) = FoxTakenCredential(false, seq, null, error, instance, gen)

        fun parse(json: String?): FoxTakenCredential {
            val m = try {
                json?.let { MiniJson.parse(it, 2) as? Map<*, *> }
            } catch (_: Exception) {
                null
            } ?: return failed("${FoxFailurePolicy.E_IPC}: take-credential reply is not a JSON object")
            val seq = m["seq"] as? Long
            val instance = (m["instance"] as? String)?.takeIf { FoxCoreStatus.validInstance(it) }
            val gen = (m["gen"] as? Long)?.takeIf { it >= 0 }
            if (m["ok"] == true) {
                val t = m["refresh_token"] as? String
                if (!FoxConfigRules.validToken(t)) return failed("${FoxFailurePolicy.E_IPC}: take-credential reply has no well-formed token", seq, instance, gen)
                // rev 2.1: an instance without a gen (or the reverse) is a broken snapshot
                if ((m["instance"] != null || m["gen"] != null) && (instance == null || gen == null || gen < 1)) {
                    return failed("${FoxFailurePolicy.E_IPC}: take-credential reply has a malformed instance/gen", seq)
                }
                return FoxTakenCredential(true, seq, t, null, instance, gen, m["acked"] as? Boolean)
            }
            val code = (m["error_code"] as? String)?.takeIf { it.startsWith("E_") && it.length <= 32 } ?: FoxFailurePolicy.E_IPC
            // the core redacts its own messages; scrub again anyway
            val msg = FoxRedact.text(m["error"] as? String ?: "failed", listOf(m["refresh_token"] as? String))!!.take(300)
            return failed("$code: $msg", seq, instance, gen)
        }
    }
}

/// FoxAckCredential request (CORE-API-2 rev 2.1 §9.6). Never a secret.
class FoxAckRequest(val instance: String, val gen: Long, val drop: Boolean = false) {
    init {
        require(FoxCoreStatus.validInstance(instance)) { "instance malformed" }
        require(gen >= 1) { "gen must be >= 1" }
    }

    fun toJson(): String = MiniJson.write(
        linkedMapOf<String, Any>("instance" to instance, "gen" to gen).apply { if (drop) put("drop", true) },
    )

    override fun toString() = "FoxAckRequest(instance=$instance, gen=$gen, drop=$drop)"

    companion object {
        val KEYS = setOf("instance", "gen", "drop")

        /// :fox-side shape check ([FoxIpc.validate]); reasons name fields only.
        fun problem(m: Map<*, *>): String? {
            if (m.keys.any { it !in KEYS }) return "unknown ack key"
            if (!validInstanceValue(m["instance"])) return "ack.instance"
            val g = m["gen"] as? Long ?: return "ack.gen"
            if (g < 1) return "ack.gen must be >= 1"
            if (m.containsKey("drop") && m["drop"] !is Boolean) return "ack.drop"
            return null
        }

        private fun validInstanceValue(v: Any?) = v is String && FoxCoreStatus.validInstance(v)
    }
}

/// FoxAckCredential reply (§9.6). Never a secret.
data class FoxAckReply(
    val ok: Boolean,
    val instance: String?,
    val gen: Long?,
    val ackedGen: Long?,
    val unacked: Boolean?,
    val held: Boolean?,
    val errorCode: String?,
    /// `instance_mismatch` | `gen_unknown` | `gen_not_newest` on E_STATE.
    val detail: String?,
    val error: String?,
) {
    val instanceMismatch: Boolean get() = !ok && errorCode == FoxFailurePolicy.E_STATE && detail == DETAIL_INSTANCE_MISMATCH

    companion object {
        const val DETAIL_INSTANCE_MISMATCH = "instance_mismatch"
        const val DETAIL_GEN_UNKNOWN = "gen_unknown"
        const val DETAIL_GEN_NOT_NEWEST = "gen_not_newest"

        fun failed(error: String): FoxAckReply {
            val code = error.substringBefore(':').takeIf { it.startsWith("E_") && it.length <= 32 } ?: FoxFailurePolicy.E_IPC
            return FoxAckReply(false, null, null, null, null, null, code, null, error.take(300))
        }

        fun parse(json: String?): FoxAckReply {
            val m = try {
                json?.takeIf { it.length <= 4096 }?.let { MiniJson.parse(it, 2) as? Map<*, *> }
            } catch (_: Exception) {
                null
            } ?: return failed("${FoxFailurePolicy.E_IPC}: ack reply is not a JSON object")
            val ok = m["ok"] as? Boolean ?: return failed("${FoxFailurePolicy.E_IPC}: ack reply has no ok")
            val code = (m["error_code"] as? String)?.takeIf { it.startsWith("E_") && it.length <= 32 }
            return FoxAckReply(
                ok = ok,
                instance = (m["instance"] as? String)?.takeIf { FoxCoreStatus.validInstance(it) },
                gen = m["gen"] as? Long,
                ackedGen = m["acked_gen"] as? Long,
                unacked = m["unacked"] as? Boolean,
                held = m["held"] as? Boolean,
                errorCode = if (ok) null else code ?: FoxFailurePolicy.E_IPC,
                detail = (m["detail"] as? String)?.take(64),
                error = if (ok) null else FoxRedact.text(m["error"] as? String ?: "failed", emptyList())!!.take(300),
            )
        }
    }
}
