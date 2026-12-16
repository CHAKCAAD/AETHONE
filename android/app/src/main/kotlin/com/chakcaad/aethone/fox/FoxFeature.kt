package com.chakcaad.aethone.fox

import android.content.Context
import android.content.pm.ApplicationInfo
import com.chakcaad.aethone.R
import java.io.File

/// Gate for everything Fox (Milestone 1 = proof of concept).
///
/// Enabled only when ALL hold:
///  1. the distribution allows downloaded native code
///     (`R.bool.fox_distribution_allowed`, false when built with
///     `-Paethone.distribution=play` — Google Play forbids apps from
///     downloading executable code; the :fox service is then also disabled in
///     the manifest via `${foxServiceEnabled}`);
///  2. the build is debuggable (M1: no release build can turn Fox on);
///  3. the runtime flag is set — default OFF, written only by the debug-only
///     PoC receiver (src/debug, adb-shell-only).
/// Nothing in Aether / Tor / Psiphon / Lantern / Smart Auto reads this.
object FoxFeature {
    private const val PREFS = "aethone_fox"
    private const val KEY_POC = "poc_enabled"

    fun distributionAllowed(ctx: Context): Boolean = ctx.resources.getBoolean(R.bool.fox_distribution_allowed)

    fun debuggable(ctx: Context): Boolean = (ctx.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    fun enabled(ctx: Context): Boolean =
        distributionAllowed(ctx) && debuggable(ctx) &&
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_POC, false)

    /// Debug PoC only. Refuses on non-debuggable or Play builds.
    fun setPocEnabled(ctx: Context, on: Boolean): Boolean {
        if (on && !(distributionAllowed(ctx) && debuggable(ctx))) return false
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(KEY_POC, on).commit()
        return true
    }

    /// App-private, excluded from backups by location (noBackupFilesDir).
    fun storeRoot(ctx: Context): File = File(ctx.noBackupFilesDir, "fox")

    /// AETHONE build number N of "x.y.z+N" (versionCode = 1000×abi + N for split APKs).
    @Suppress("DEPRECATION")
    fun appBuild(ctx: Context): Int {
        val pi = ctx.packageManager.getPackageInfo(ctx.packageName, 0)
        val code = if (android.os.Build.VERSION.SDK_INT >= 28) pi.longVersionCode else pi.versionCode.toLong()
        return (code % 1000).toInt()
    }

    fun device(ctx: Context) = FoxDeviceContext(
        android.os.Build.SUPPORTED_ABIS.toList(), android.os.Build.VERSION.SDK_INT, appBuild(ctx),
    )
}
