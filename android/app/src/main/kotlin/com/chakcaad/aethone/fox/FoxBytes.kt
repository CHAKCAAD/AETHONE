package com.chakcaad.aethone.fox

import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest

/// Small byte helpers. java.util.Base64 needs API 26 and this app's minSdk
/// is 24 (no core-library desugaring), so standard Base64 (RFC 4648 §4) is
/// decoded here. Pure JVM.
internal object FoxBytes {
    private val DEC = IntArray(128) { -1 }.also { t ->
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".forEachIndexed { i, c -> t[c.code] = i }
    }

    /// Strict: standard alphabet, '=' padding required to a multiple of 4.
    fun base64Decode(s: String): ByteArray {
        require(s.length % 4 == 0) { "base64 length" }
        val pad = when {
            s.endsWith("==") -> 2
            s.endsWith("=") -> 1
            else -> 0
        }
        val out = ByteArray(s.length / 4 * 3 - pad)
        var o = 0
        var i = 0
        while (i < s.length) {
            var acc = 0
            for (j in 0 until 4) {
                val c = s[i + j]
                val v = if (c == '=' && i + j >= s.length - pad) 0 else {
                    require(c.code < 128 && DEC[c.code] >= 0) { "base64 char" }
                    DEC[c.code]
                }
                acc = (acc shl 6) or v
            }
            for (k in 2 downTo 0) {
                if (o < out.size) out[o++] = (acc shr (8 * k) and 0xFF).toByte() else break
            }
            i += 4
        }
        return out
    }

    fun hex(b: ByteArray): String {
        val sb = StringBuilder(b.size * 2)
        for (x in b) {
            val v = x.toInt() and 0xFF
            sb.append("0123456789abcdef"[v ushr 4]).append("0123456789abcdef"[v and 0xF])
        }
        return sb.toString()
    }

    fun sha256(f: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        FileInputStream(f).use { ins ->
            val buf = ByteArray(64 * 1024)
            while (true) {
                val n = ins.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return hex(md.digest())
    }

    fun sha256(b: ByteArray): String = hex(MessageDigest.getInstance("SHA-256").digest(b))
}
