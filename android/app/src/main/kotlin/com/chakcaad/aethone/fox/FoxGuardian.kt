package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson

/// M4 S2 — core_api 2 guardian mode, app side (docs CORE-API-2 §3, §5, §7).
/// Pure JVM.
///
/// Credentials (FxA refresh/session/access tokens) live in memory only, in
/// these objects, for as long as the caller holds them. They are written
/// into a config/request JSON only for the Messenger hop to ":fox" (same
/// uid) and from there into the core. Every toString() here is redacted, no
/// validation message ever contains a value, and [FoxRedact] scrubs any
/// JSON that may still carry one before it can reach a log or a Reply's
/// toString. (A JVM String cannot be wiped; dropping the reference is the
/// only "erase" available — FoxStop drops the core's copy.)

/// One FxA credential for `guardian.credential` / a refresh request.
sealed class FoxCredential {
    /// OAuth refresh token (the daily case), optionally with a head-start
    /// access token + its expiry (Unix s); both or neither.
    class Refresh(val refreshToken: String, val accessToken: String? = null, val accessExpiresAt: Long? = null) : FoxCredential() {
        init {
            require(FoxConfigRules.validToken(refreshToken)) { "refresh_token malformed" }
            require((accessToken == null) == (accessExpiresAt == null)) { "access_token and access_expires_at go together" }
            if (accessToken != null) require(FoxConfigRules.validToken(accessToken)) { "access_token malformed" }
            if (accessExpiresAt != null) require(accessExpiresAt > 0) { "access_expires_at must be > 0" }
        }

        override fun toJsonMap(): Map<String, Any> = linkedMapOf<String, Any>("refresh_token" to refreshToken).apply {
            if (accessToken != null) { put("access_token", accessToken); put("access_expires_at", accessExpiresAt!!) }
        }

        override fun toString() = "FoxCredential.Refresh(<redacted>${if (accessToken != null) ", access=<redacted>" else ""})"
    }

    /// FxA session token from the WebView sign-in; exchanged once by the core
    /// (then FoxTakeCredential gives the refresh token to store instead).
    class Session(val sessionToken: String) : FoxCredential() {
        init {
            require(FoxConfigRules.validToken(sessionToken)) { "session_token malformed" }
        }

        override fun toJsonMap(): Map<String, Any> = linkedMapOf("session_token" to sessionToken)
        override fun toString() = "FoxCredential.Session(<redacted>)"
    }

    abstract fun toJsonMap(): Map<String, Any>
    final override fun equals(other: Any?) = other is FoxCredential && other.javaClass == javaClass && other.toJsonMap() == toJsonMap()
    final override fun hashCode() = toJsonMap().hashCode()
}

/// The `guardian` object of an api-2 START config. Null fields are omitted
/// (the core then uses its defaults); the bounds are those of CORE-API-2 §3.
class FoxGuardianConfig(
    val credential: FoxCredential,
    val endpoint: String? = null,
    val server: String? = null,
    val country: String? = null,
    val transports: List<String>? = null,
    val dns: List<String>? = null,
    val dnsSystemFallback: Boolean = false,
    val doubledPathRetry: Boolean = false,
    val startTimeoutMs: Int? = null,
    val connectTimeoutMs: Int? = null,
    /// CORE-API-2 rev 2.1 §9.7 rotation deferral. Set ONLY when the loaded
    /// core reported capability credential_ack (a 2.0 core refuses the
    /// unknown field with E_CONFIG); emitted only when true.
    val credentialAck: Boolean = false,
) {
    init {
        // Same rules as the :fox-side validator, applied to the map we emit.
        val p = FoxConfigRules.guardianProblem(toJsonMap())
        require(p == null) { p ?: "" }
    }

    fun toJsonMap(): Map<String, Any> = linkedMapOf<String, Any>("credential" to credential.toJsonMap()).apply {
        endpoint?.let { put("endpoint", it) }
        server?.let { put("server", it) }
        country?.let { put("country", it) }
        transports?.let { put("transports", it) }
        dns?.let { put("dns", it) }
        if (dnsSystemFallback) put("dns_system_fallback", true)
        if (doubledPathRetry) put("doubled_path_retry", true)
        startTimeoutMs?.let { put("start_timeout_ms", it.toLong()) }
        connectTimeoutMs?.let { put("connect_timeout_ms", it.toLong()) }
        if (credentialAck) put("credential_ack", true)
    }

    /// How long FoxStart may block in the core (§2: up to start_timeout_ms).
    fun effectiveStartTimeoutMs(): Long = (startTimeoutMs ?: FoxConfigRules.DEFAULT_START_TIMEOUT_MS).toLong()

    override fun toString() = "FoxGuardianConfig(credential=$credential, server=${server ?: "auto"}, country=${country ?: "auto"}, transports=${transports ?: "default"}, credentialAck=$credentialAck)"
}

/// FoxRefresh request (CORE-API-2 §5). At least one action.
class FoxRefreshRequest(val credential: FoxCredential? = null, val renew: Boolean = false, val networkChanged: Boolean = false) {
    init {
        require(credential != null || renew || networkChanged) { "refresh: nothing to do" }
    }

    fun toJson(): String = MiniJson.write(
        linkedMapOf<String, Any>().apply {
            credential?.let { put("credential", it.toJsonMap()) }
            if (renew) put("renew", true)
            if (networkChanged) put("network_changed", true)
        },
    )

    /// FoxRefresh with a credential may block up to the core's 60 s exchange.
    fun ipcTimeoutMs(): Long = FoxConfigRules.DEFAULT_START_TIMEOUT_MS + FoxConfigRules.IPC_MARGIN_MS

    override fun toString() = "FoxRefreshRequest(credential=${if (credential != null) "<redacted>" else "none"}, renew=$renew, networkChanged=$networkChanged)"
}

/// Shape rules of the api-2 START config and the refresh request, shared by
/// the builders above and by [FoxIpc.validate] in ":fox". Every reason
/// names a field, never a value.
object FoxConfigRules {
    const val MIN_TOKEN = 16
    const val MAX_TOKEN = 4096
    const val MAX_SOCKS_CRED = 255
    const val MAX_START_TIMEOUT_MS = 180_000L
    const val MAX_CONNECT_TIMEOUT_MS = 60_000L
    const val DEFAULT_START_TIMEOUT_MS = 60_000
    /// Added to a blocking core call's own bound for the IPC wait.
    const val IPC_MARGIN_MS = 15_000L
    const val MAX_ENDPOINT = 2048
    const val MAX_DNS = 16
    const val MAX_DNS_SPEC = 512

    val START_KEYS = setOf("listen_host", "listen_port", "socks_username", "socks_password", "mode", "guardian")
    val GUARDIAN_KEYS = setOf(
        "credential", "endpoint", "server", "country", "transports", "dns",
        "dns_system_fallback", "doubled_path_retry", "start_timeout_ms", "connect_timeout_ms",
        "credential_ack",
    )
    val CREDENTIAL_KEYS = setOf("refresh_token", "session_token", "access_token", "access_expires_at")
    val REFRESH_KEYS = setOf("credential", "renew", "network_changed")
    val TRANSPORTS = setOf("h2", "h1")

    /// internal/host validSecret: 16..4096 bytes of printable ASCII without
    /// space, '"' or '\'.
    fun validToken(s: String?): Boolean {
        if (s == null || s.length < MIN_TOKEN || s.length > MAX_TOKEN) return false
        return s.all { it.code in 0x21..0x7e && it != '"' && it != '\\' }
    }

    private fun printable(s: String) = s.all { it.code in 0x20..0x7e }

    /// Whole START config (direct or guardian). Null = acceptable.
    fun startProblem(m: Map<*, *>): String? {
        if (m.keys.any { it !in START_KEYS }) return "unknown config key"
        if (m["listen_host"] != "127.0.0.1") return "listen_host must be 127.0.0.1"
        val port = m["listen_port"] as? Long ?: return "listen_port"
        if (port < 0 || port > 65535) return "listen_port"
        val u = m["socks_username"] as? String
        val p = m["socks_password"] as? String
        if (u.isNullOrEmpty() || p.isNullOrEmpty()) return "credentials required"
        if (u.length > MAX_SOCKS_CRED || p.length > MAX_SOCKS_CRED || !printable(u) || !printable(p)) return "credentials malformed"
        val hasGuardian = m.containsKey("guardian")
        return when (val mode = m["mode"]) {
            null, "direct" -> if (hasGuardian) "guardian object forbidden in direct mode" else null
            "guardian" -> {
                val g = m["guardian"] as? Map<*, *> ?: return "mode guardian needs a guardian object"
                guardianProblem(g)
            }
            else -> if (mode is String) "mode must be direct or guardian" else "mode"
        }
    }

    fun guardianProblem(g: Map<*, *>): String? {
        if (g.keys.any { it !in GUARDIAN_KEYS }) return "unknown guardian key"
        credentialProblem(g["credential"], "guardian.credential")?.let { return it }
        if (g.containsKey("endpoint")) {
            val e = g["endpoint"] as? String ?: return "guardian.endpoint"
            if (e.isNotEmpty() && (!e.startsWith("https://") || e.length > MAX_ENDPOINT || e.length <= 8 || e.any { it.code !in 0x21..0x7e })) return "guardian.endpoint must be https://"
        }
        if (g.containsKey("server")) {
            val s = g["server"] as? String ?: return "guardian.server"
            if (s.isNotEmpty() && !hostPort(s)) return "guardian.server must be host:port"
        }
        if (g.containsKey("country")) {
            val c = g["country"] as? String ?: return "guardian.country"
            if (c.isNotEmpty() && !(c.length == 2 && c.all { it in 'A'..'Z' || it in 'a'..'z' })) return "guardian.country must be a 2-letter code"
        }
        if (g.containsKey("transports")) {
            val t = g["transports"] as? List<*> ?: return "guardian.transports"
            if (t.any { it !is String || it !in TRANSPORTS }) return "guardian.transports: only h2, h1"
            if (t.toSet().size != t.size) return "guardian.transports: duplicate"
        }
        if (g.containsKey("dns")) {
            val d = g["dns"] as? List<*> ?: return "guardian.dns"
            if (d.size > MAX_DNS) return "guardian.dns: too many"
            if (d.any { it !is String || it.isEmpty() || it.length > MAX_DNS_SPEC || it.any { ch -> ch.code !in 0x21..0x7e } }) return "guardian.dns: malformed entry"
        }
        for (k in listOf("dns_system_fallback", "doubled_path_retry", "credential_ack")) if (g.containsKey(k) && g[k] !is Boolean) return "guardian.$k"
        if (g.containsKey("start_timeout_ms")) {
            val v = g["start_timeout_ms"] as? Long ?: return "guardian.start_timeout_ms"
            if (v < 0 || v > MAX_START_TIMEOUT_MS) return "guardian.start_timeout_ms out of range (0..180000)"
        }
        if (g.containsKey("connect_timeout_ms")) {
            val v = g["connect_timeout_ms"] as? Long ?: return "guardian.connect_timeout_ms"
            if (v < 0 || v > MAX_CONNECT_TIMEOUT_MS) return "guardian.connect_timeout_ms out of range (0..60000)"
        }
        return null
    }

    fun credentialProblem(v: Any?, where: String): String? {
        val c = v as? Map<*, *> ?: return "$where is required"
        if (c.keys.any { it !in CREDENTIAL_KEYS }) return "unknown $where key"
        val r = c["refresh_token"]
        val s = c["session_token"]
        val a = c["access_token"]
        val ax = c["access_expires_at"]
        if ((r == null) == (s == null)) return "$where needs exactly one of refresh_token or session_token"
        for (t in listOf(r, s, a)) if (t != null && (t !is String || !validToken(t))) return "$where holds a malformed token (16..4096 printable ASCII)"
        if (a != null && r == null) return "$where.access_token only with refresh_token"
        if ((a == null) != (ax == null)) return "$where.access_token and access_expires_at go together"
        if (ax != null && (ax !is Long || ax <= 0)) return "$where.access_expires_at"
        return null
    }

    fun refreshProblem(m: Map<*, *>): String? {
        if (m.keys.any { it !in REFRESH_KEYS }) return "unknown refresh key"
        for (k in listOf("renew", "network_changed")) if (m.containsKey(k) && m[k] !is Boolean) return k
        if (m.containsKey("credential")) credentialProblem(m["credential"], "credential")?.let { return it }
        if (!m.containsKey("credential") && m["renew"] != true && m["network_changed"] != true) return "refresh: nothing to do"
        return null
    }

    private fun hostPort(s: String): Boolean {
        if (s.length > 255 || s.any { it.code !in 0x21..0x7e }) return false
        val i = s.lastIndexOf(':')
        if (i <= 0 || i == s.length - 1) return false
        val host = s.substring(0, i)
        val port = s.substring(i + 1)
        if (!port.all { it in '0'..'9' } || port.length > 5 || port.toInt() !in 1..65535) return false
        return if (host.startsWith("[")) host.endsWith("]") && host.length > 2 else ':' !in host
    }
}

/// Last line of defence for logs and toString(): replaces the VALUE of every
/// credential-bearing JSON key with <redacted>, and any [secrets] verbatim.
object FoxRedact {
    const val MASK = "<redacted>"
    val SECRET_KEYS = listOf("refresh_token", "session_token", "access_token", "socks_password", "socks_username")
    private val keyed = Regex("\"(" + SECRET_KEYS.joinToString("|") + ")\"\\s*:\\s*\"(?:[^\"\\\\]|\\\\.)*\"")

    fun json(s: String?): String? = s?.replace(keyed) { "\"${it.groupValues[1]}\":\"$MASK\"" }

    fun text(s: String?, secrets: Collection<String?>): String? {
        var out = json(s) ?: return null
        for (x in secrets) if (!x.isNullOrEmpty() && x.length >= 4) out = out.replace(x, MASK)
        return out
    }
}
