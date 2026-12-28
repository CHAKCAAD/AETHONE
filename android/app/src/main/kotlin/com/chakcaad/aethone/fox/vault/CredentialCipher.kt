package com.chakcaad.aethone.fox.vault

/// M4 A1 — the vault's only view of cryptography. Pure JVM interface so the
/// whole vault (format, atomic writes, recovery, rotation) is testable with
/// a JCE fake; production binds [AndroidKeystoreCredentialCipher].
///
/// Contract every implementation keeps:
///  * AEAD (AES-256-GCM, 128-bit tag): [seal] authenticates [aad]; [open]
///    fails with [CipherFailure.Kind.AUTH_FAILED] on any bit change of IV,
///    ciphertext, tag or AAD — and on a wrong key (GCM cannot tell those apart).
///  * [seal] uses a fresh random 12-byte IV per call (Keystore generates it;
///    the caller never chooses one) and returns it.
///  * [open] NEVER creates a key. [seal] creates one only when the caller
///    passes mayCreateKey=true (the vault does so only while it holds no
///    record that depends on the old key). A missing or invalidated key is
///    reported, never silently replaced — the vault turns it into
///    RecoveryRequired.
///  * Exceptions carry a [CipherFailure.Kind] only: no plaintext, no key
///    material, no provider message (which may quote inputs).
interface CredentialCipher {
    /// Identifies the key slot (alias generation). Written into every record
    /// header and bound into the AAD; a record for another slot is refused.
    val keyId: Int

    /// True if the key exists (no crypto operation, never creates it).
    @Throws(CipherFailure::class)
    fun hasKey(): Boolean

    @Throws(CipherFailure::class)
    fun seal(plaintext: ByteArray, aad: ByteArray, mayCreateKey: Boolean): Sealed

    @Throws(CipherFailure::class)
    fun open(iv: ByteArray, ciphertext: ByteArray, aad: ByteArray): ByteArray

    /// Crypto-shred: delete the key. Idempotent. Only on an explicit wipe
    /// (sign-out, or the user confirming recovery) — never as error handling.
    @Throws(CipherFailure::class)
    fun destroyKey()

    class Sealed(val iv: ByteArray, val ciphertext: ByteArray) {
        override fun toString() = "Sealed(iv=${iv.size}B, ciphertext=${ciphertext.size}B)"
    }

    companion object {
        const val IV_BYTES = 12
        const val TAG_BITS = 128
        const val TAG_BYTES = TAG_BITS / 8
    }
}

/// Classified cipher failure. The message is the kind name only.
class CipherFailure(val kind: Kind) : Exception(kind.name) {
    enum class Kind {
        /// Tag mismatch: tampered IV/ciphertext/AAD, or a wrong key. Deterministic.
        AUTH_FAILED,

        /// KeyPermanentlyInvalidatedException / UnrecoverableKeyException /
        /// unusable key. Deterministic: retrying cannot help.
        KEY_INVALIDATED,

        /// The key alias is gone while data needs it (keystore reset, data
        /// restored to another device, "clear credentials"). Deterministic.
        KEY_MISSING,

        /// Keystore daemon busy / provider hiccup. Retry later; never wipe.
        TRANSIENT,
    }

    val deterministic: Boolean get() = kind != Kind.TRANSIENT
}
