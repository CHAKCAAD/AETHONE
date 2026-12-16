package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson
import java.security.SecureRandom

/// One Fox session's loopback SOCKS5 parameters. Credentials are fresh
/// random values per session (never persisted, never logged; [toString] is
/// redacted). Port 1823 is the Fox slot next to Aether/Tor/Psiphon/Lantern
/// (1819–1822, shield/SocksAuth.kt). Pure JVM.
class FoxSession private constructor(val port: Int, val username: String, val password: String) {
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

    override fun toString() = "FoxSession(127.0.0.1:$port, credentials=<redacted>)"
}
