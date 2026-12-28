package com.chakcaad.aethone.fox.vault

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.security.KeyStore
import javax.crypto.SecretKey

/// Instrumented row I1 (docs/M4-A1-VAULT.md §8.3): the REAL AndroidKeyStore
/// cipher and the REAL Android vault I/O, on an emulator (CI job
/// fox-emulator in android-debug.yml). Synthetic tokens only.
@RunWith(AndroidJUnit4::class)
class FoxVaultInstrumentedTest {
    private val ctx: Context get() = ApplicationProvider.getApplicationContext()
    private val testAlias = "aethone_fox_vault_itest"
    private val aad = "fox-itest-aad".toByteArray()
    private val token = "ITEST-refresh-0001-0123456789abcdef0123456789abcdef"

    private fun ks() = KeyStore.getInstance(AndroidKeystoreCredentialCipher.PROVIDER).apply { load(null) }

    @Before @After fun cleanTestAlias() {
        runCatching { AndroidKeystoreCredentialCipher(testAlias).destroyKey() }
    }

    @Test fun keystoreRoundTrip_randomIv_nonExportableKey() {
        val c = AndroidKeystoreCredentialCipher(testAlias)
        assertFalse(c.hasKey())
        val a = c.seal(token.toByteArray(), aad, mayCreateKey = true)
        val b = c.seal(token.toByteArray(), aad, mayCreateKey = false)
        assertTrue(c.hasKey())
        assertEquals(CredentialCipher.IV_BYTES, a.iv.size)
        assertFalse("fresh IV per seal", a.iv.contentEquals(b.iv))
        assertArrayEquals(token.toByteArray(), c.open(a.iv, a.ciphertext, aad))
        assertArrayEquals(token.toByteArray(), c.open(b.iv, b.ciphertext, aad))
        val key = ks().getKey(testAlias, null) as SecretKey
        assertNull("AndroidKeyStore never exports the key", key.encoded)
    }

    @Test fun openNeverCreatesAKey() {
        val c = AndroidKeystoreCredentialCipher(testAlias)
        try {
            c.open(ByteArray(CredentialCipher.IV_BYTES), ByteArray(32), aad); fail()
        } catch (e: CipherFailure) {
            assertEquals(CipherFailure.Kind.KEY_MISSING, e.kind)
        }
        try {
            c.seal(token.toByteArray(), aad, mayCreateKey = false); fail()
        } catch (e: CipherFailure) {
            assertEquals(CipherFailure.Kind.KEY_MISSING, e.kind)
        }
        assertFalse(c.hasKey())
    }

    @Test fun tamperAndWrongAadFailTheTag_destroyedKeyIsMissing() {
        val c = AndroidKeystoreCredentialCipher(testAlias)
        val s = c.seal(token.toByteArray(), aad, mayCreateKey = true)
        val ct = s.ciphertext.copyOf().also { it[0] = (it[0].toInt() xor 1).toByte() }
        for ((iv, data, ad) in listOf(Triple(s.iv, ct, aad), Triple(s.iv, s.ciphertext, "other".toByteArray()))) {
            try {
                c.open(iv, data, ad); fail()
            } catch (e: CipherFailure) {
                assertEquals(CipherFailure.Kind.AUTH_FAILED, e.kind)
            }
        }
        c.destroyKey()
        assertFalse(c.hasKey())
        try {
            c.open(s.iv, s.ciphertext, aad); fail()
        } catch (e: CipherFailure) {
            assertEquals(CipherFailure.Kind.KEY_MISSING, e.kind)
        }
    }

    @Test fun androidVaultIo_realDir_storeReopenRead_noPlaintext_wipeShredsKey() {
        val dir = AndroidVaultIo.vaultDir(ctx)
        assertEquals(File(ctx.noBackupFilesDir, "fox/vault"), dir)
        AndroidVaultIo.open(ctx).use { v ->
            if (v.state() !is VaultState.Empty) v.wipe()
            v.store(StoredCredential(StoredCredential.Kind.REFRESH, token, 3, 0x1234))
            assertTrue(v.state() is VaultState.Ready)
            try {
                AndroidVaultIo.open(ctx); fail("single writer")
            } catch (_: FoxVault.VaultBusyException) {
            }
        }
        // real directory fsync through android.system.Os
        AndroidVaultIo.dirSync.sync(dir)
        val files = dir.listFiles()!!.filter { it.isFile }
        assertTrue(files.any { it.name == FoxVault.COMMITTED_FILE })
        for (f in files) assertFalse("${f.name} holds the token in clear", String(f.readBytes(), Charsets.ISO_8859_1).contains(token))
        AndroidVaultIo.open(ctx).use { v ->
            val r = v.read()
            assertNotNull(r)
            assertEquals(token, r!!.token)
            assertEquals(3L, r.coreSeq)
            assertTrue(v.wipe() is VaultState.Empty)
        }
        assertFalse("wipe destroyed the production key", AndroidKeystoreCredentialCipher().hasKey())
        assertFalse(File(dir, FoxVault.COMMITTED_FILE).exists())
    }
}
