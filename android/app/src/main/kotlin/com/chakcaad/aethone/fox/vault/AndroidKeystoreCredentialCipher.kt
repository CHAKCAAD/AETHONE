package com.chakcaad.aethone.fox.vault

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import java.security.InvalidKeyException
import java.security.KeyStore
import java.security.KeyStoreException
import java.security.ProviderException
import java.security.UnrecoverableKeyException
import javax.crypto.AEADBadTagException
import javax.crypto.BadPaddingException
import javax.crypto.Cipher
import javax.crypto.IllegalBlockSizeException
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/// M4 A1 — production [CredentialCipher]: one AES-256-GCM key in the
/// AndroidKeyStore. Compiles on the JVM against android.jar; only runs on a
/// device (Robolectric has no AndroidKeyStore provider) — covered by the
/// instrumented row I1 requested in docs/M4-A1-VAULT.md.
///
/// Key properties (deliberate, see doc §3):
///  * non-extractable by construction (AndroidKeyStore never exports secret
///    key material; getEncoded() == null),
///  * ENCRYPT|DECRYPT, GCM, NoPadding, 256 bit,
///  * randomized encryption required (default) ⇒ the keystore generates the
///    12-byte IV; we only read it back and check its length,
///  * NO user-authentication binding and NO unlocked-device requirement:
///    always-on VPN reconnects must read the credential while the screen is
///    locked. This is the conscious difference from ShieldBiometric.
///  * created lazily and only when the vault says it may ([seal] with
///    mayCreateKey=true); [open] never creates.
class AndroidKeystoreCredentialCipher(
    private val alias: String = DEFAULT_ALIAS,
    override val keyId: Int = DEFAULT_KEY_ID,
) : CredentialCipher {
    companion object {
        const val PROVIDER = "AndroidKeyStore"
        const val DEFAULT_ALIAS = "aethone_fox_vault_k1"
        const val DEFAULT_KEY_ID = 1
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
    }

    private fun keyStore(): KeyStore = try {
        KeyStore.getInstance(PROVIDER).apply { load(null) }
    } catch (_: Exception) {
        throw CipherFailure(CipherFailure.Kind.TRANSIENT)
    }

    private fun existingKey(): SecretKey? {
        val ks = keyStore()
        return try {
            if (!ks.containsAlias(alias)) return null
            ks.getKey(alias, null) as? SecretKey ?: throw CipherFailure(CipherFailure.Kind.KEY_INVALIDATED)
        } catch (e: CipherFailure) {
            throw e
        } catch (_: UnrecoverableKeyException) {
            throw CipherFailure(CipherFailure.Kind.KEY_INVALIDATED)
        } catch (_: KeyStoreException) {
            throw CipherFailure(CipherFailure.Kind.TRANSIENT)
        } catch (_: ProviderException) {
            throw CipherFailure(CipherFailure.Kind.TRANSIENT)
        }
    }

    private fun createKey(): SecretKey = try {
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setKeySize(256)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setRandomizedEncryptionRequired(true)
            .setUserAuthenticationRequired(false)
            .build()
        KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER).run {
            init(spec)
            generateKey()
        }
    } catch (_: Exception) {
        throw CipherFailure(CipherFailure.Kind.TRANSIENT)
    }

    override fun hasKey(): Boolean = try {
        keyStore().containsAlias(alias)
    } catch (_: KeyStoreException) {
        throw CipherFailure(CipherFailure.Kind.TRANSIENT)
    }

    override fun seal(plaintext: ByteArray, aad: ByteArray, mayCreateKey: Boolean): CredentialCipher.Sealed {
        val key = existingKey() ?: if (mayCreateKey) createKey() else throw CipherFailure(CipherFailure.Kind.KEY_MISSING)
        return try {
            val c = Cipher.getInstance(TRANSFORMATION)
            c.init(Cipher.ENCRYPT_MODE, key) // keystore picks a random IV
            c.updateAAD(aad)
            val ct = c.doFinal(plaintext)
            val iv = c.iv ?: throw CipherFailure(CipherFailure.Kind.TRANSIENT)
            if (iv.size != CredentialCipher.IV_BYTES) throw CipherFailure(CipherFailure.Kind.KEY_INVALIDATED)
            CredentialCipher.Sealed(iv, ct)
        } catch (e: CipherFailure) {
            throw e
        } catch (e: Exception) {
            throw classify(e)
        }
    }

    override fun open(iv: ByteArray, ciphertext: ByteArray, aad: ByteArray): ByteArray {
        if (iv.size != CredentialCipher.IV_BYTES) throw CipherFailure(CipherFailure.Kind.AUTH_FAILED)
        val key = existingKey() ?: throw CipherFailure(CipherFailure.Kind.KEY_MISSING)
        return try {
            val c = Cipher.getInstance(TRANSFORMATION)
            c.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(CredentialCipher.TAG_BITS, iv))
            c.updateAAD(aad)
            c.doFinal(ciphertext)
        } catch (e: Exception) {
            throw classify(e)
        }
    }

    override fun destroyKey() {
        try {
            val ks = keyStore()
            if (ks.containsAlias(alias)) ks.deleteEntry(alias)
        } catch (_: KeyStoreException) {
            throw CipherFailure(CipherFailure.Kind.TRANSIENT)
        }
    }

    private fun classify(e: Exception): CipherFailure = CipherFailure(
        when (e) {
            is AEADBadTagException -> CipherFailure.Kind.AUTH_FAILED
            is KeyPermanentlyInvalidatedException -> CipherFailure.Kind.KEY_INVALIDATED
            is UnrecoverableKeyException -> CipherFailure.Kind.KEY_INVALIDATED
            is InvalidKeyException -> CipherFailure.Kind.KEY_INVALIDATED
            is BadPaddingException -> CipherFailure.Kind.AUTH_FAILED
            is IllegalBlockSizeException -> CipherFailure.Kind.TRANSIENT // keystore daemon (old doc §2.4)
            else -> CipherFailure.Kind.TRANSIENT // KeyStoreException, ProviderException, ...
        },
    )

    override fun toString() = "AndroidKeystoreCredentialCipher(keyId=$keyId)"
}
