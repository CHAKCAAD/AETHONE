package com.chakcaad.aethone.update

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.Settings
import android.util.Log
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest
import java.util.concurrent.Executors

/**
 * GitHub issue #16 item 3 — the in-app updater's native half
 * (`aethone/updater`). It never installs silently: [install] re-verifies the
 * APK (SHA-256, package name, versionCode, signer == installed signer ==
 * [PINNED_SIGNER_SHA256]) and only then opens the SYSTEM package installer,
 * which asks the user to confirm. Hashing / archive parsing run on a worker
 * thread; results are posted back on the main thread.
 *
 * Touches nothing of the VPN service, Family Shield, Hybrid Routing or the
 * traffic meter.
 */
object UpdateChannel {
    private const val TAG = "AethoneUpdater"
    const val CHANNEL = "aethone/updater"

    /**
     * The pinned release-signing certificate — source: docs/releases/1.0.5.md
     * («Android signing certificate SHA-256 (unchanged since 1.0.4)»). The Dart
     * copy lives in lib/updater/signing_pin.dart; test/updater_test.dart
     * asserts both copies equal the release document.
     */
    const val PINNED_SIGNER_SHA256 =
        "2E:69:DC:89:A5:35:93:F5:F4:83:B8:75:79:A6:17:2D:56:34:0D:FB:18:D4:76:E6:89:A5:34:8A:C0:AD:A7:07"

    private const val APK_MIME = "application/vnd.android.package-archive"
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun register(activity: Activity, messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "info" -> result.success(info(activity))
                // Paths from Dart are only ever honoured INSIDE cache/updates/
                // (canonical, no symlink) — see [insideUpdates].
                "sha256" -> background(result) {
                    val path = call.argument<String>("path") ?: error("path")
                    val f = insideUpdates(activity, File(path)) ?: error("path outside cache/updates")
                    sha256Hex(f)
                }
                "inspectApk" -> background(result) {
                    val path = call.argument<String>("path") ?: error("path")
                    val f = insideUpdates(activity, File(path)) ?: error("path outside cache/updates")
                    inspect(activity, f)
                }
                "freeSpace" -> background(result) {
                    StatFs(updatesDir(activity).absolutePath).availableBytes
                }
                "canRequestInstalls" -> result.success(canRequestInstalls(activity))
                "openInstallSettings" -> result.success(openInstallSettings(activity))
                "install" -> {
                    val path = call.argument<String>("path")
                    val sha = call.argument<String>("sha256")
                    val minCode = call.argument<Number>("minVersionCode")?.toLong() ?: Long.MAX_VALUE
                    val size = call.argument<Number>("size")?.toLong() ?: -1L
                    if (path == null || sha == null || size <= 0L) {
                        result.success("bad-args")
                    } else {
                        install(activity, File(path), sha, minCode, size, result)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun <T> background(result: MethodChannel.Result, block: () -> T) {
        worker.execute {
            try {
                val v = block()
                main.post { result.success(v) }
            } catch (t: Throwable) {
                Log.w(TAG, "updater call failed", t)
                main.post { result.error("updater", t.javaClass.simpleName, null) }
            }
        }
    }

    private fun updatesDir(activity: Activity): File =
        File(activity.cacheDir, "updates").apply { mkdirs() }

    /**
     * [file] resolved canonically, or null when it is not a DIRECT child of
     * cache/updates/ (traversal `..`, another directory, or a symlink whose
     * canonical target lies elsewhere all fail).
     */
    private fun insideUpdates(activity: Activity, file: File): File? {
        val dir = updatesDir(activity).canonicalFile
        val canonical = file.canonicalFile
        if (canonical.parentFile != dir) return null
        // A symlink inside the dir pointing elsewhere is caught above; one
        // pointing to a sibling is caught here (absolute != canonical).
        if (file.absoluteFile.parentFile?.canonicalFile != dir) return null
        if (file.absoluteFile.name != canonical.name) return null
        return canonical
    }

    /** Deletes [file] only when its canonical path is inside cache/updates/. */
    private fun deleteInsideUpdates(activity: Activity, file: File) {
        try {
            val dir = updatesDir(activity).canonicalFile
            val abs = file.absoluteFile
            if (abs.parentFile?.canonicalFile == dir) abs.delete()
        } catch (t: Throwable) {
            Log.w(TAG, "cleanup failed", t)
        }
    }

    private fun info(activity: Activity): Map<String, Any?> {
        val pm = activity.packageManager
        val pi = installedPackageInfo(pm, activity.packageName)
        return mapOf(
            "packageName" to activity.packageName,
            "versionName" to (pi?.versionName ?: ""),
            "versionCode" to (pi?.let { PackageInfoCompat.getLongVersionCode(it) } ?: -1L),
            "abis" to Build.SUPPORTED_ABIS.toList(),
            "signers" to signersOf(pi),
            "updatesDir" to updatesDir(activity).absolutePath,
            "sdk" to Build.VERSION.SDK_INT,
        )
    }

    @Suppress("DEPRECATION")
    private fun installedPackageInfo(pm: PackageManager, pkg: String): PackageInfo? = try {
        if (Build.VERSION.SDK_INT >= 28) {
            pm.getPackageInfo(pkg, PackageManager.GET_SIGNING_CERTIFICATES)
        } else {
            pm.getPackageInfo(pkg, PackageManager.GET_SIGNATURES)
        }
    } catch (t: Throwable) {
        null
    }

    @Suppress("DEPRECATION")
    private fun archiveInfo(pm: PackageManager, file: File): PackageInfo? {
        if (Build.VERSION.SDK_INT >= 28) {
            val pi = pm.getPackageArchiveInfo(file.absolutePath, PackageManager.GET_SIGNING_CERTIFICATES)
            if (pi?.signingInfo != null) return pi
        }
        // API < 28, or a platform that leaves signingInfo null for archives.
        return pm.getPackageArchiveInfo(file.absolutePath, PackageManager.GET_SIGNATURES)
    }

    /** SHA-256 (colon-separated, upper-case) of the CURRENT signer(s). */
    @Suppress("DEPRECATION")
    private fun signersOf(pi: PackageInfo?): List<String> {
        if (pi == null) return emptyList()
        val sigs: Array<Signature>? = if (Build.VERSION.SDK_INT >= 28 && pi.signingInfo != null) {
            pi.signingInfo!!.apkContentsSigners
        } else {
            pi.signatures
        }
        return sigs?.map { certSha256(it.toByteArray()) } ?: emptyList()
    }

    private fun certSha256(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes)
            .joinToString(":") { "%02X".format(it.toInt() and 0xff) }

    private fun sha256Hex(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        FileInputStream(file).use { input ->
            val buf = ByteArray(256 * 1024)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it.toInt() and 0xff) }
    }

    private fun inspect(activity: Activity, file: File): Map<String, Any?>? {
        if (!file.isFile) return null
        val pi = archiveInfo(activity.packageManager, file) ?: return null
        return mapOf(
            "packageName" to pi.packageName,
            "versionName" to (pi.versionName ?: ""),
            "versionCode" to PackageInfoCompat.getLongVersionCode(pi),
            "signers" to signersOf(pi),
        )
    }

    private fun canRequestInstalls(activity: Activity): Boolean =
        if (Build.VERSION.SDK_INT >= 26) activity.packageManager.canRequestPackageInstalls() else true

    /** true only when a settings screen was actually started. */
    private fun openInstallSettings(activity: Activity): Boolean {
        val candidates = if (Build.VERSION.SDK_INT >= 26) {
            listOf(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${activity.packageName}"),
                ),
                // Some OEM builds lack the per-app screen; the global list
                // still lets the user find AETHONE.
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES),
            )
        } else {
            listOf(Intent(Settings.ACTION_SECURITY_SETTINGS))
        }
        for (intent in candidates) {
            try {
                if (intent.resolveActivity(activity.packageManager) == null) continue
                activity.startActivity(intent)
                return true
            } catch (t: Throwable) {
                Log.w(TAG, "install settings not available: ${intent.action}", t)
            }
        }
        return false
    }

    private fun norm(s: String) = s.replace(Regex("[^0-9A-Fa-f]"), "").uppercase()

    /**
     * Defense in depth: Dart verified already; the file is checked AGAIN here,
     * right before the hand-off, so nothing can swap it in between. Order:
     * canonical path inside cache/updates/ (no traversal, no symlink) → is a
     * file → `.apk` → exact expected size → SHA-256 → package name →
     * versionCode > installed (and ≥ minVersionCode) → exactly ONE signer on
     * the archive, == the installed app's single signer == the pin →
     * canRequestPackageInstalls() → ACTION_VIEW installer intent. A file
     * that fails a content check is deleted (only inside cache/updates/).
     * Never a silent install: the system installer asks the user.
     */
    private fun install(
        activity: Activity,
        file: File,
        expectedSha: String,
        minVersionCode: Long,
        expectedSize: Long,
        result: MethodChannel.Result,
    ) {
        worker.execute {
            var target: File? = null
            val verdict: String = try {
                val f = insideUpdates(activity, file)
                target = f
                val pinned = norm(PINNED_SIGNER_SHA256)
                val own = installedPackageInfo(activity.packageManager, activity.packageName)
                val ownSigners = signersOf(own).map(::norm)
                val ownCode = own?.let { PackageInfoCompat.getLongVersionCode(it) } ?: Long.MAX_VALUE
                when {
                    f == null -> "bad-path"
                    !f.isFile -> "missing"
                    !f.name.endsWith(".apk") -> "bad-path"
                    f.length() != expectedSize -> "size"
                    !sha256Hex(f).equals(expectedSha, ignoreCase = true) -> "checksum"
                    else -> {
                        val pi = archiveInfo(activity.packageManager, f)
                        val apkSigners = signersOf(pi).map(::norm)
                        when {
                            pi == null -> "unreadable"
                            pi.packageName != activity.packageName -> "package"
                            PackageInfoCompat.getLongVersionCode(pi) <= ownCode -> "version"
                            PackageInfoCompat.getLongVersionCode(pi) < minVersionCode -> "version"
                            ownSigners.size != 1 || ownSigners[0] != pinned -> "installed-signer"
                            apkSigners.size != 1 -> "multiple-signers"
                            apkSigners[0] != pinned || apkSigners[0] != ownSigners[0] -> "signer"
                            else -> "ok"
                        }
                    }
                }
            } catch (t: Throwable) {
                Log.w(TAG, "pre-install verification failed", t)
                "error"
            }
            // A file that failed a CONTENT check is removed (never a path we
            // refused to resolve, never anything outside cache/updates/).
            if (verdict in setOf("size", "checksum", "unreadable", "package", "version",
                    "multiple-signers", "signer")) {
                target?.let { deleteInsideUpdates(activity, it) }
            }
            main.post {
                if (verdict != "ok") {
                    result.success(verdict)
                    return@post
                }
                // Re-checked right before launching: the user may have
                // revoked «install unknown apps» since Dart asked.
                if (!canRequestInstalls(activity)) {
                    result.success("needs-permission")
                    return@post
                }
                try {
                    val uri = FileProvider.getUriForFile(
                        activity,
                        "${activity.packageName}.updater.fileprovider",
                        target!!,
                    )
                    val intent = Intent(Intent.ACTION_VIEW)
                        .setDataAndType(uri, APK_MIME)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    activity.startActivity(intent)
                    result.success("started")
                } catch (t: Throwable) {
                    Log.w(TAG, "installer launch failed", t)
                    result.success("launch-failed")
                }
            }
        }
    }
}

/** Own subclass so the manifest entry can never collide with a library's. */
class UpdateFileProvider : FileProvider()
