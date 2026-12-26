package com.chakcaad.aethone.fox.vault

import com.chakcaad.aethone.fox.FoxConfigRules
import java.nio.ByteBuffer
import java.nio.charset.StandardCharsets

/// What the vault keeps for the account: one FxA credential plus the
/// app-side generation and the core instance/seq it was taken from.
/// toString never prints the token.
class StoredCredential(
    val kind: Kind,
    val token: String,
    /// The core's credential_seq when this token was taken (-1 = unknown,
    /// e.g. a session token captured from the sign-in page). Only comparable
    /// with a seq from the same :fox instance ([coreInstance]).
    val coreSeq: Long = UNKNOWN,
    /// FoxIpc.KEY_INSTANCE nonce of the :fox process that handed it out
    /// (0 = unknown).
    val coreInstance: Long = 0,
) {
    enum class Kind(val code: Int) {
        REFRESH(1),
        SESSION(2),
        ;

        companion object {
            fun of(code: Int): Kind? = entries.firstOrNull { it.code == code }
        }
    }

    init {
        require(FoxConfigRules.validToken(token)) { "token malformed" }
        require(coreSeq >= UNKNOWN) { "coreSeq" }
    }

    /// Constant-time token comparison (no early exit on the first byte).
    fun sameToken(other: String): Boolean =
        java.security.MessageDigest.isEqual(token.toByteArray(StandardCharsets.US_ASCII), other.toByteArray(StandardCharsets.US_ASCII))

    override fun toString() = "StoredCredential(kind=$kind, token=<redacted>, coreSeq=$coreSeq, coreInstance=$coreInstance)"
    override fun equals(other: Any?) = other is StoredCredential && other.kind == kind && sameToken(other.token) &&
        other.coreSeq == coreSeq && other.coreInstance == coreInstance
    override fun hashCode() = (kind.hashCode() * 31 + coreSeq.hashCode()) * 31 + coreInstance.hashCode()

    companion object {
        const val UNKNOWN = -1L
    }
}

/// A decrypted, verified record: the credential with the generation and
/// time it was sealed at.
class VaultRecord(val type: RecordType, val generation: Long, val savedAtMs: Long, val credential: StoredCredential) {
    override fun toString() = "VaultRecord(type=$type, generation=$generation, savedAtMs=$savedAtMs, credential=$credential)"
}

enum class RecordType(val code: Int) {
    COMMITTED(1),
    PENDING(2),
}

/// Binary record format v1 (big-endian), one record per file:
///
/// ```
/// off len  field
///  0   4   magic "AFV1"
///  4   1   format version = 1
///  5   1   record type (1 committed, 2 pending)
///  6   1   key id (cipher slot)
///  7   1   iv length = 12
///  8   8   generation (u63, >= 1)
/// 16  12   IV
/// 28   4   ciphertext length n (incl. 16-byte tag)
/// 32   n   AES-256-GCM ciphertext || tag
/// AAD = bytes[0..16) || "com.chakcaad.aethone/fox-vault/v1"
/// ```
/// The AAD binds magic, version, record type, key id and generation, so a
/// pending record cannot be replayed as committed, a header edit or a
/// generation swap fails the tag, and a v2 reader never misreads v1.
///
/// Plaintext v1:
/// ```
/// pv u8 = 1 | kind u8 | generation u64 (== header) | coreSeq i64 | coreInstance i64 |
/// savedAtMs i64 | tokenLen u16 | token (printable ASCII, FoxConfigRules.validToken)
/// ```
/// Parsing is strict: exact lengths, known codes only, nothing guessed.
object VaultRecordFormat {
    val MAGIC = byteArrayOf('A'.code.toByte(), 'F'.code.toByte(), 'V'.code.toByte(), '1'.code.toByte())
    const val VERSION = 1
    const val PLAINTEXT_VERSION = 1
    const val HEADER_BYTES = 16
    const val PREFIX_BYTES = HEADER_BYTES + CredentialCipher.IV_BYTES + 4
    const val MAX_FILE_BYTES = 16 * 1024
    private const val PLAIN_FIXED = 1 + 1 + 8 + 8 + 8 + 8 + 2
    val PURPOSE: ByteArray = "com.chakcaad.aethone/fox-vault/v1".toByteArray(StandardCharsets.US_ASCII)

    /// Why a file could not be turned into a record. Never contains data.
    class FormatException(val problem: Problem) : Exception(problem.name)

    enum class Problem { BAD_MAGIC, UNSUPPORTED_VERSION, WRONG_RECORD_TYPE, KEY_ID_MISMATCH, BAD_LENGTH, BAD_GENERATION, BAD_PLAINTEXT }

    fun header(type: RecordType, keyId: Int, generation: Long): ByteArray {
        require(generation >= 1) { "generation" }
        require(keyId in 0..255) { "keyId" }
        return ByteBuffer.allocate(HEADER_BYTES).put(MAGIC).put(VERSION.toByte()).put(type.code.toByte())
            .put(keyId.toByte()).put(CredentialCipher.IV_BYTES.toByte()).putLong(generation).array()
    }

    fun aad(header: ByteArray): ByteArray = header + PURPOSE

    fun encodePlaintext(generation: Long, savedAtMs: Long, c: StoredCredential): ByteArray {
        val t = c.token.toByteArray(StandardCharsets.US_ASCII)
        return ByteBuffer.allocate(PLAIN_FIXED + t.size).put(PLAINTEXT_VERSION.toByte()).put(c.kind.code.toByte())
            .putLong(generation).putLong(c.coreSeq).putLong(c.coreInstance).putLong(savedAtMs)
            .putShort(t.size.toShort()).put(t).array()
    }

    /// Seals one record into its file bytes.
    fun encode(cipher: CredentialCipher, type: RecordType, generation: Long, savedAtMs: Long, c: StoredCredential, mayCreateKey: Boolean): ByteArray {
        val h = header(type, cipher.keyId, generation)
        val plain = encodePlaintext(generation, savedAtMs, c)
        val sealed = try {
            cipher.seal(plain, aad(h), mayCreateKey)
        } finally {
            plain.fill(0)
        }
        require(sealed.iv.size == CredentialCipher.IV_BYTES) { "cipher returned a bad IV length" }
        return ByteBuffer.allocate(PREFIX_BYTES + sealed.ciphertext.size).put(h).put(sealed.iv)
            .putInt(sealed.ciphertext.size).put(sealed.ciphertext).array()
    }

    /// Verifies and decrypts. Throws [FormatException] (structure) or
    /// [CipherFailure] (authentication / key) — the caller classifies.
    fun decode(cipher: CredentialCipher, expected: RecordType, bytes: ByteArray): VaultRecord {
        if (bytes.size < PREFIX_BYTES + CredentialCipher.TAG_BYTES || bytes.size > MAX_FILE_BYTES) throw FormatException(Problem.BAD_LENGTH)
        val b = ByteBuffer.wrap(bytes)
        val magic = ByteArray(4).also { b.get(it) }
        if (!magic.contentEquals(MAGIC)) throw FormatException(Problem.BAD_MAGIC)
        if (b.get().toInt() and 0xff != VERSION) throw FormatException(Problem.UNSUPPORTED_VERSION)
        if (b.get().toInt() and 0xff != expected.code) throw FormatException(Problem.WRONG_RECORD_TYPE)
        if (b.get().toInt() and 0xff != cipher.keyId) throw FormatException(Problem.KEY_ID_MISMATCH)
        if (b.get().toInt() and 0xff != CredentialCipher.IV_BYTES) throw FormatException(Problem.BAD_LENGTH)
        val gen = b.long
        if (gen < 1) throw FormatException(Problem.BAD_GENERATION)
        val iv = ByteArray(CredentialCipher.IV_BYTES).also { b.get(it) }
        val n = b.int
        if (n != bytes.size - PREFIX_BYTES || n < CredentialCipher.TAG_BYTES) throw FormatException(Problem.BAD_LENGTH)
        val ct = ByteArray(n).also { b.get(it) }
        val plain = cipher.open(iv, ct, aad(bytes.copyOfRange(0, HEADER_BYTES)))
        try {
            return parsePlaintext(expected, gen, plain)
        } finally {
            plain.fill(0)
        }
    }

    private fun parsePlaintext(type: RecordType, headerGen: Long, plain: ByteArray): VaultRecord {
        fun bad(): Nothing = throw FormatException(Problem.BAD_PLAINTEXT)
        if (plain.size < PLAIN_FIXED) bad()
        val b = ByteBuffer.wrap(plain)
        if (b.get().toInt() and 0xff != PLAINTEXT_VERSION) bad()
        val kind = StoredCredential.Kind.of(b.get().toInt() and 0xff) ?: bad()
        if (b.long != headerGen) bad()
        val seq = b.long
        val inst = b.long
        val saved = b.long
        val len = b.short.toInt() and 0xffff
        if (len != plain.size - PLAIN_FIXED) bad()
        val tb = ByteArray(len).also { b.get(it) }
        val token = String(tb, StandardCharsets.US_ASCII)
        tb.fill(0)
        if (!FoxConfigRules.validToken(token) || seq < StoredCredential.UNKNOWN) bad()
        return VaultRecord(type, headerGen, saved, StoredCredential(kind, token, seq, inst))
    }
}
