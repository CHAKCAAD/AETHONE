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
    /// M4.3 C3: owner-only modes are enforced, not assumed from the app umask.
    fun open(context: Context): FoxVault {
        val dir = vaultDir(context)
        if (!dir.isDirectory) dir.mkdirs()
        restrict(dir)
        val v = FoxVault.open(dir, AndroidKeystoreCredentialCipher(), dirSync)
        restrict(dir)
        return v
    }

    /// Owner-only modes on the vault tree (defence in depth: app processes
    /// run with umask 077 and app data is already private to the uid):
    /// `fox/` and `fox/vault/` 0700, every regular file in the vault 0600.
    /// Never world/group readable, never executable. Best effort: a failing
    /// chmod is not fatal (the platform's per-app sandbox still applies).
    fun restrict(dir: File) {
        for (d in listOfNotNull(dir.parentFile, dir)) chmodQuiet(d, MODE_DIR)
        dir.listFiles()?.filter { it.isFile }?.forEach { chmodQuiet(it, MODE_FILE) }
    }

    const val MODE_DIR = 0x1c0 // 0700
    const val MODE_FILE = 0x180 // 0600

    private fun chmodQuiet(f: File, mode: Int) {
        try { Os.chmod(f.path, mode) } catch (_: ErrnoException) {}
    }
}
