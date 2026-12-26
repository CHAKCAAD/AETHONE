package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson
import java.security.SecureRandom

/// One Fox session's loopback SOCKS5 parameters. Credentials are fresh
/// random values per session (never persisted, never logged; [toString] is
/// redacted). Port 1824 ([FoxPorts.FOX_SOCKS]) is the Fox slot next to
/// Aether/Tor/Psiphon/Lantern (1819–1822, shield/SocksAuth.kt); 1823 is the
/// user HTTP proxy default and is never Fox's. Pure JVM.
///
/// M3.2 port contract: [port] is what was REQUESTED (0 = let the kernel
/// choose). [boundPort] is what the core actually bound, known only after a
/// successful start ([bound]); clients dial [endpointPort] and never [port].
///
/// M4 S2: a session is either direct (core_api 1 shape, exactly the four
/// api-1 keys — still valid on an api-1 core) or guardian ([guardian] set,
/// core_api 2 only). The FxA credential is held in memory in [guardian] for
/// the life of this object only; [toString] never shows it, and
/// [configJson] — the one place it is serialised — must go straight into the
/// START Bundle, never into a log.
class FoxSession private constructor(
    val port: Int,
    val username: String,
    val password: String,
    val boundPort: Int? = null,
    val guardian: FoxGuardianConfig? = null,
) {
    companion object {
        const val FOX_SOCKS_PORT = FoxPorts.FOX_SOCKS
        private val rnd = SecureRandom()

        private fun token(bytes: Int): String {
            val b = ByteArray(bytes)
            rnd.nextBytes(b)
            return FoxBytes.hex(b)
        }

        /// M4 S3: usernames are "fox" + 16 hex chars (64 random bits, as
        /// before) — letters and digits only, so the same credentials are
        /// valid for zeptun's `[handler.socks5]` (shield/SocksAuth.tomlLines
        /// requires letters+digits, 1..255) and for the core (username
        /// 8..255, password 16..255 bytes). The old "fox-" prefix made
        /// tomlLines throw. Password: 48 hex chars (192 bits), unchanged.
        const val USERNAME_PREFIX = "fox"
        const val USERNAME_RANDOM_BYTES = 8
        const val PASSWORD_RANDOM_BYTES = 24

        private fun newUsername() = USERNAME_PREFIX + token(USERNAME_RANDOM_BYTES)
        private fun newPassword() = token(PASSWORD_RANDOM_BYTES)

        /// Mirrors SocksAuth.tomlLines' rule with ASCII only (stricter than
        /// Char.isLetterOrDigit, which also admits non-ASCII letters).
        fun socksAuthCompatible(v: String): Boolean = v.length in 1..255 && v.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' }

        fun create(port: Int = FOX_SOCKS_PORT): FoxSession {
            require(port in 0..65535)
            return FoxSession(port, newUsername(), newPassword())
        }

        /// M4 S2: a guardian-mode session (core_api 2) with fresh random
        /// SOCKS credentials and the given FxA credential/options.
        fun guardian(guardian: FoxGuardianConfig, port: Int = FOX_SOCKS_PORT): FoxSession {
            require(port in 0..65535)
            return FoxSession(port, newUsername(), newPassword(), guardian = guardian)
        }

        /// IPC wait for a direct START (the core binds and returns at once).
        const val DIRECT_START_IPC_MS = 15_000L
    }

    val mode: String get() = if (guardian != null) FoxCoreStatus.MODE_GUARDIAN else FoxCoreStatus.MODE_DIRECT

    /// How long the client waits for this session's START reply: guardian
    /// FoxStart blocks up to start_timeout_ms (CORE-API-2 §2), so a fixed
    /// 15 s IPC timeout would wrongly mark a healthy :fox UNRESPONSIVE.
    fun startIpcTimeoutMs(): Long = guardian?.let { it.effectiveStartTimeoutMs() + FoxConfigRules.IPC_MARGIN_MS } ?: DIRECT_START_IPC_MS

    /// The same credentials with the port the core really bound.
    fun bound(actual: Int): FoxSession {
        require(actual in 1..65535) { "bound port $actual" }
        require(port == 0 || port == actual) { "core bound $actual, requested $port" }
        return FoxSession(port, username, password, actual, guardian)
    }

    /// The port to dial. Fails loudly for a session that never started, so a
    /// probe can never connect to "127.0.0.1:0".
    fun endpointPort(): Int = boundPort ?: error("${FoxFailurePolicy.E_IPC}: session not started (no bound port)")

    /// The JSON config for FoxNative.nativeStart. Direct: exactly the
    /// core_api-1 keys (no `mode`, so an api-1 core accepts it). Guardian:
    /// adds `mode` + `guardian` (core_api 2). No UDP switch exists: the core
    /// is TCP-only and rejects UDP ASSOCIATE. CONTAINS SECRETS — never log.
    fun configJson(): String = MiniJson.write(
        linkedMapOf<String, Any>(
            "listen_host" to "127.0.0.1",
            "listen_port" to port.toLong(),
            "socks_username" to username,
            "socks_password" to password,
        ).apply {
            if (guardian != null) {
                put("mode", FoxCoreStatus.MODE_GUARDIAN)
                put("guardian", guardian.toJsonMap())
            }
        },
    )

    override fun toString() = "FoxSession(127.0.0.1:${boundPort ?: port}${if (boundPort == null) " requested" else ""}, mode=$mode, credentials=<redacted>)"
}
