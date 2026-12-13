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
                "sha256" -> background(result) {
                    val path = call.argument<String>("path") ?: error("path")
                    sha256Hex(File(path))
                }
                "inspectApk" -> background(result) {
                    val path = call.argument<String>("path") ?: error("path")
                    inspect(activity, File(path))
                }
                "canRequestInstalls" -> result.success(canRequestInstalls(activity))
                "openInstallSettings" -> {
                    openInstallSettings(activity)
                    result.success(null)
                }
                "install" -> {
                    val path = call.argument<String>("path")
                    val sha = call.argument<String>("sha256")
                    val minCode = call.argument<Number>("minVersionCode")?.toLong() ?: Long.MAX_VALUE
                    if (path == null || sha == null) {
                        result.success("bad-args")
                    } else {
                        install(activity, File(path), sha, minCode, result)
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

    private fun openInstallSettings(activity: Activity) {
        try {
            val intent = if (Build.VERSION.SDK_INT >= 26) {
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${activity.packageName}"),
                )
            } else {
                Intent(Settings.ACTION_SECURITY_SETTINGS)
            }
            activity.startActivity(intent)
        } catch (t: Throwable) {
            Log.w(TAG, "install settings not available", t)
        }
    }

    private fun norm(s: String) = s.replace(Regex("[^0-9A-Fa-f]"), "").uppercase()

    /**
     * Defense in depth: Dart verified already; the file is checked AGAIN here,
     * right before the hand-off, so nothing can swap it in between.
     */
    private fun install(
        activity: Activity,
        file: File,
        expectedSha: String,
        minVersionCode: Long,
        result: MethodChannel.Result,
    ) {
        worker.execute {
            val verdict: String = try {
                val dir = updatesDir(activity).canonicalFile
                val f = file.canonicalFile
                val pinned = norm(PINNED_SIGNER_SHA256)
                val ownSigners = signersOf(
                    installedPackageInfo(activity.packageManager, activity.packageName),
                ).map(::norm).toSet()
                val own = installedPackageInfo(activity.packageManager, activity.packageName)
                val ownCode = own?.let { PackageInfoCompat.getLongVersionCode(it) } ?: Long.MAX_VALUE
                when {
                    f.parentFile != dir || !f.isFile || !f.name.endsWith(".apk") -> "bad-path"
                    !sha256Hex(f).equals(expectedSha, ignoreCase = true) -> "checksum"
                    else -> {
                        val pi = archiveInfo(activity.packageManager, f)
                        val apkSigners = signersOf(pi).map(::norm).toSet()
                        when {
                            pi == null -> "unreadable"
                            pi.packageName != activity.packageName -> "package"
                            PackageInfoCompat.getLongVersionCode(pi) <= ownCode -> "version"
                            PackageInfoCompat.getLongVersionCode(pi) < minVersionCode -> "version"
                            ownSigners != setOf(pinned) -> "installed-signer"
                            apkSigners != setOf(pinned) -> "signer"
                            else -> "ok"
                        }
                    }
                }
            } catch (t: Throwable) {
                Log.w(TAG, "pre-install verification failed", t)
                "error"
            }
            main.post {
                if (verdict != "ok") {
                    result.success(verdict)
                    return@post
                }
                try {
                    val uri = FileProvider.getUriForFile(
                        activity,
                        "${activity.packageName}.updater.fileprovider",
                        file.canonicalFile,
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
