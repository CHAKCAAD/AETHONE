package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson
import java.security.SecureRandom

/// One Fox session's loopback SOCKS5 parameters. Credentials are fresh
/// random values per session (never persisted, never logged; [toString] is
/// redacted). Port 1823 is the Fox slot next to Aether/Tor/Psiphon/Lantern
/// (1819–1822, shield/SocksAuth.kt). Pure JVM.
///
/// M3.2 port contract: [port] is what was REQUESTED (0 = let the kernel
/// choose). [boundPort] is what the core actually bound, known only after a
/// successful start ([bound]); clients dial [endpointPort] and never [port].
class FoxSession private constructor(
    val port: Int,
    val username: String,
    val password: String,
    val boundPort: Int? = null,
) {
    companion object {
        const val FOX_SOCKS_PORT = 1823
        private val rnd = SecureRandom()

        private fun token(bytes: Int): String {
            val b = ByteArray(bytes)
            rnd.nextBytes(b)
            return FoxBytes.hex(b)
        }

        fun create(port: Int = FOX_SOCKS_PORT): FoxSession {
            require(port in 0..65535)
            return FoxSession(port, "fox-" + token(8), token(24))
        }
    }

    /// The same credentials with the port the core really bound.
    fun bound(actual: Int): FoxSession {
        require(actual in 1..65535) { "bound port $actual" }
        require(port == 0 || port == actual) { "core bound $actual, requested $port" }
        return FoxSession(port, username, password, actual)
    }

    /// The port to dial. Fails loudly for a session that never started, so a
    /// probe can never connect to "127.0.0.1:0".
    fun endpointPort(): Int = boundPort ?: error("${FoxFailurePolicy.E_IPC}: session not started (no bound port)")

    /// The JSON config for FoxNative.nativeStart (core_api 1). No UDP switch
    /// exists: v1 is TCP-only and the core rejects UDP ASSOCIATE.
    fun configJson(): String = MiniJson.write(
        linkedMapOf(
            "listen_host" to "127.0.0.1",
            "listen_port" to port.toLong(),
            "socks_username" to username,
            "socks_password" to password,
        ),
    )

    override fun toString() = "FoxSession(127.0.0.1:${boundPort ?: port}${if (boundPort == null) " requested" else ""}, credentials=<redacted>)"
}
