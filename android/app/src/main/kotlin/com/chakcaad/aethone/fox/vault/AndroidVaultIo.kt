package com.chakcaad.aethone.fox.vault

import android.content.Context
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.io.IOException

/// M4 A1 — Android bindings of the vault. Not wired into any existing code
/// yet (that is A4's FoxAccount/FoxEngine, owned by the coordinator); this
/// file only offers the one correct way to open the production vault.
object AndroidVaultIo {
    /// `noBackupFilesDir/fox/vault`: excluded from Auto Backup by the
    /// platform; a copy restored elsewhere is undecryptable anyway (Keystore
    /// keys never leave the device) and lands in RecoveryRequired(KEY_MISSING).
    const val RELATIVE_DIR = "fox/vault"

    fun vaultDir(context: Context): File = File(context.noBackupFilesDir, RELATIVE_DIR)

    /// fsync(2) of the directory via android.system.Os (API 21+; java.nio.file
    /// would need API 26 and minSdk is 24).
    val dirSync = VaultDirSync { dir ->
        try {
            val fd = Os.open(dir.path, OsConstants.O_RDONLY, 0)
            try {
                Os.fsync(fd)
            } finally {
                Os.close(fd)
            }
        } catch (e: ErrnoException) {
            throw IOException("dir fsync errno ${e.errno}")
        }
    }

    /// Main process only. Throws [FoxVault.VaultBusyException] if already open.
    fun open(context: Context): FoxVault =
        FoxVault.open(vaultDir(context), AndroidKeystoreCredentialCipher(), dirSync)
}
