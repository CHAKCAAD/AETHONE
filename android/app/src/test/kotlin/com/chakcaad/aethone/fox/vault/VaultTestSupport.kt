package com.chakcaad.aethone.fox.vault

import java.io.File
import java.security.SecureRandom
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/// JCE AES-256-GCM stand-in for the AndroidKeyStore cipher (Robolectric has
/// no AndroidKeyStore provider). Same contract: random 12-byte IV per seal,
/// AAD authenticated, never creates a key on open, creates on seal only when
/// allowed. Switches simulate keystore failures.
class FakeCredentialCipher(override val keyId: Int = 1, startWithKey: Boolean = false) : CredentialCipher {
    private val rnd = SecureRandom()
    var key: ByteArray? = if (startWithKey) newKey() else null

    /// Failure injected into every open() / seal() while set.
    var failOpen: CipherFailure.Kind? = null
    var failSeal: CipherFailure.Kind? = null
    var keysCreated = 0
        private set
    var keysDestroyed = 0
        private set
    val ivs = mutableListOf<ByteArray>()

    private fun newKey() = ByteArray(32).also { rnd.nextBytes(it) }

    /// Same key bytes, separate instance (a "restart" with the same Keystore).
    fun sameKeystore(): FakeCredentialCipher = FakeCredentialCipher(keyId).also { it.key = key?.copyOf() }

    @Synchronized
    override fun hasKey() = key != null

    @Synchronized
    override fun seal(plaintext: ByteArray, aad: ByteArray, mayCreateKey: Boolean): CredentialCipher.Sealed {
        failSeal?.let { throw CipherFailure(it) }
        val k = key ?: if (mayCreateKey) newKey().also { key = it; keysCreated++ } else throw CipherFailure(CipherFailure.Kind.KEY_MISSING)
        val iv = ByteArray(CredentialCipher.IV_BYTES).also { rnd.nextBytes(it) }
        ivs += iv.copyOf()
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, SecretKeySpec(k, "AES"), GCMParameterSpec(CredentialCipher.TAG_BITS, iv))
        c.updateAAD(aad)
        return CredentialCipher.Sealed(iv, c.doFinal(plaintext))
    }

    @Synchronized
    override fun open(iv: ByteArray, ciphertext: ByteArray, aad: ByteArray): ByteArray {
        failOpen?.let { throw CipherFailure(it) }
        val k = key ?: throw CipherFailure(CipherFailure.Kind.KEY_MISSING)
        if (iv.size != CredentialCipher.IV_BYTES) throw CipherFailure(CipherFailure.Kind.AUTH_FAILED)
        return try {
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.DECRYPT_MODE, SecretKeySpec(k, "AES"), GCMParameterSpec(CredentialCipher.TAG_BITS, iv))
            c.updateAAD(aad)
            c.doFinal(ciphertext)
        } catch (_: AEADBadTagException) {
            throw CipherFailure(CipherFailure.Kind.AUTH_FAILED)
        }
    }

    @Synchronized
    override fun destroyKey() {
        if (key != null) keysDestroyed++
        key = null
    }
}

/// Counts directory fsyncs; does a real one on the JVM where possible.
class CountingDirSync : VaultDirSync {
    @Volatile var count = 0
    override fun sync(dir: File) {
        synchronized(this) { count++ }
        try {
            java.nio.channels.FileChannel.open(dir.toPath(), java.nio.file.StandardOpenOption.READ).use { it.force(true) }
        } catch (_: Exception) {
            // some file systems refuse fsync on a directory; durability is a device concern
        }
    }
}

class SimulatedCrash(val point: VaultFaults.Point) : RuntimeException("simulated crash at $point")

/// Synthetic, obviously fake tokens (never a real credential).
object Tokens {
    fun refresh(n: Int) = "TEST-refresh-%04d-0123456789abcdef0123456789abcdef".format(n)
    fun session(n: Int) = "TEST-session-%04d-fedcba9876543210fedcba9876543210".format(n)
}

fun refresh(n: Int, seq: Long = StoredCredential.UNKNOWN, inst: Long = 0) = StoredCredential(StoredCredential.Kind.REFRESH, Tokens.refresh(n), seq, inst)
