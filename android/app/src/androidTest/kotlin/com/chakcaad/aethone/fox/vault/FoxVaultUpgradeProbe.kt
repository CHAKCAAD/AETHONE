package com.chakcaad.aethone.fox.vault

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/// Install-chain probe (CI job fox-emulator): run ONLY by method name —
/// writeBeforeUpgrade on versionCode N, then `adb install -r` N+1, then
/// readAfterUpgrade. Proves the vault file AND its AndroidKeyStore key
/// survive an in-place update (same package, same signer). Never part of
/// a plain class run (order matters).
@RunWith(AndroidJUnit4::class)
class FoxVaultUpgradeProbe {
    private val ctx: Context get() = ApplicationProvider.getApplicationContext()
    private val token = "UPGRADE-refresh-0001-0123456789abcdef0123456789abcdef"

    @Test fun writeBeforeUpgrade() {
        AndroidVaultIo.open(ctx).use { v ->
            if (v.state() !is VaultState.Empty) v.wipe()
            v.store(StoredCredential(StoredCredential.Kind.REFRESH, token, 1, 0))
            assertTrue(v.state() is VaultState.Ready)
        }
    }

    @Test fun readAfterUpgrade() {
        AndroidVaultIo.open(ctx).use { v ->
            assertTrue("vault after upgrade: ${v.state()}", v.state() is VaultState.Ready)
            assertEquals(token, v.read()!!.token)
            v.wipe()
        }
    }
}
