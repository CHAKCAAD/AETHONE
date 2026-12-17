package com.chakcaad.aethone.fox

import android.content.Context
import android.content.pm.ApplicationInfo
import java.io.File
import java.io.FileOutputStream
import java.io.IOException

/// Gate for everything Fox.
///
/// AETHONE is NOT distributed on Google Play (owner decision, Phase 1.1), so
/// there is no distribution gate any more: download + load of the Fox core is
/// part of normal Release builds. What still gates it:
///  1. the runtime flag — default OFF (no UI yet; written by the debug PoC
///     receiver, later by the Fox settings screen);
///  2. trust readiness ([FoxReleaseReadiness]): a non-debuggable build can
///     only turn Fox on once production manifest keys are pinned in
///     [FoxPinnedKeys.RELEASE]. That list is EMPTY until the owner approves
///     production keys, so Release activation is wired and ready, pending key
///     pinning. Test keys are never pinned as release keys
///     (FoxReleaseReadinessTest enforces it).
/// Nothing in Aether / Tor / Psiphon / Lantern / Smart Auto reads this, and
/// Fox is not part of AUTO.
object FoxFeature {
    private const val PREFS = "aethone_fox"
    private const val KEY_ENABLED = "poc_enabled" // M1 key name kept: legacy source for the migration below

    fun debuggable(ctx: Context): Boolean = (ctx.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    fun activationReady(ctx: Context): Boolean = FoxReleaseReadiness.activationReady(debuggable(ctx), FoxPinnedKeys.RELEASE)

    /// Cross-process source of truth for the runtime flag (P1.2). SharedPreferences
    /// are cached per process for the life of the process, so ":fox" kept seeing
    /// the value it loaded first (e.g. OFF after a disable) even after the main
    /// process turned Fox back on. The flag file is re-read on every call.
    fun flag(ctx: Context) = FoxFeatureFlag(File(ctx.noBackupFilesDir, FoxFeatureFlag.FILE_NAME))

    /// Main-process view. A missing flag file (install that predates P1.2)
    /// is migrated once from the legacy SharedPreferences value; the main
    /// process is the only writer.
    fun enabled(ctx: Context): Boolean {
        if (!activationReady(ctx)) return false
        val f = flag(ctx)
        f.read()?.let { return it }
        val legacy = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_ENABLED, false)
        runCatching { f.write(legacy) }
        return legacy
    }

    /// ":fox" view: fresh read of the flag file on every call, never written
    /// from :fox. Before the main process has migrated (no file yet) it falls
    /// back to the legacy preference, which a fresh :fox process reads from
    /// disk on first use; every later change writes the file, which then wins.
    fun enabledFresh(ctx: Context): Boolean {
        if (!activationReady(ctx)) return false
        return flag(ctx).read() ?: ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_ENABLED, false)
    }

    /// Sets the runtime flag. Refuses to turn it on while trust is not ready
    /// (release build without pinned production keys). The flag file (read by
    /// :fox) is written first and atomically; the preference is a legacy mirror.
    fun setEnabled(ctx: Context, on: Boolean): Boolean {
        if (on && !activationReady(ctx)) return false
        try {
            flag(ctx).write(on)
        } catch (_: IOException) {
            return false
        }
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(KEY_ENABLED, on).commit()
        return true
    }

    @Deprecated("M1 name", ReplaceWith("setEnabled(ctx, on)"))
    fun setPocEnabled(ctx: Context, on: Boolean): Boolean = setEnabled(ctx, on)

    /// App-private, excluded from backups by location (noBackupFilesDir).
    fun storeRoot(ctx: Context): File = File(ctx.noBackupFilesDir, "fox")

    /// AETHONE build number N of "x.y.z+N" (versionCode = 1000×abi + N for split APKs).
    @Suppress("DEPRECATION")
    fun appBuild(ctx: Context): Int {
        val pi = ctx.packageManager.getPackageInfo(ctx.packageName, 0)
        val code = if (android.os.Build.VERSION.SDK_INT >= 28) pi.longVersionCode else pi.versionCode.toLong()
        return (code % 1000).toInt()
    }

    fun store(ctx: Context) = FoxCoreStore(storeRoot(ctx), appBuild(ctx))

    fun device(ctx: Context) = FoxDeviceContext(
        android.os.Build.SUPPORTED_ABIS.toList(), android.os.Build.VERSION.SDK_INT, appBuild(ctx),
    )
}

/// Pure-JVM release-readiness rules (unit-tested).
object FoxReleaseReadiness {
    /// Debuggable builds may use the PoC test keys they pass explicitly.
    /// Release builds need at least one pinned production key (two expected:
    /// active + standby) — with none, every manifest fails UNKNOWN_KEY anyway,
    /// and the flag is refused so no UI shows a feature that cannot work.
    fun activationReady(debuggable: Boolean, releasePins: List<FoxPinnedKey>): Boolean =
        debuggable || releasePins.isNotEmpty()

    /// Problems with a release pin list; empty = acceptable. [forbiddenKeyIds]
    /// are known test/PoC key ids that must never be pinned for release.
    fun pinProblems(releasePins: List<FoxPinnedKey>, forbiddenKeyIds: Set<String>): List<String> {
        val p = ArrayList<String>()
        if (releasePins.isNotEmpty() && releasePins.size < 2) p += "pin active AND standby key (got ${releasePins.size})"
        if (releasePins.map { it.keyId }.toSet().size != releasePins.size) p += "duplicate key id"
        releasePins.filter { it.keyId in forbiddenKeyIds }.forEach { p += "test key ${it.keyId} pinned as release key" }
        return p
    }
}

/// Pure-JVM runtime flag file shared by the main process (writer) and ":fox"
/// (reader). Content is exactly "1" (on) or "0" (off). Replaced atomically
/// (temp + fsync + rename(2)), so a reader sees the old or the new value,
/// never a torn one. No caching: every [read] goes to the file. Anything
/// unreadable or unexpected reads as OFF (fail closed).
class FoxFeatureFlag(private val file: File) {
    companion object {
        const val FILE_NAME = "fox_enabled.flag"
    }

    /// null = no flag file yet (legacy install before the migration).
    fun read(): Boolean? {
        if (!file.exists()) return null
        val t = try {
            file.readText()
        } catch (_: IOException) {
            return false
        }
        return t == "1"
    }

    @Throws(IOException::class)
    fun write(on: Boolean) {
        file.parentFile?.mkdirs()
        val tmp = File(file.parentFile, file.name + ".tmp")
        FileOutputStream(tmp).use { it.write(if (on) byteArrayOf('1'.code.toByte()) else byteArrayOf('0'.code.toByte())); it.flush(); it.fd.sync() }
        if (!tmp.renameTo(file)) {
            tmp.delete()
            throw IOException("atomic rename of ${file.name} failed")
        }
    }
}
