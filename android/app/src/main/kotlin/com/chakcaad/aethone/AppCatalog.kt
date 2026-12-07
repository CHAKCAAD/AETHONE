package com.chakcaad.aethone

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.util.LruCache
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/// Owner round 25 (item 9) — the per-app tunnel picker's data source.
///
/// * `installedApps` — every LAUNCHABLE app (label + package + system flag),
///   AETHONE itself excluded, sorted by label. Visibility on Android 11+
///   comes from the manifest's `<queries>` MAIN/LAUNCHER intent (already
///   declared; QUERY_ALL_PACKAGES is NOT used — it is Play-restricted).
/// * `appIcons` — a BATCH of launcher icons as PNG bytes, rendered from
///   `PackageManager.getApplicationIcon` (adaptive icons included: the
///   drawable is drawn into an ARGB_8888 bitmap at [ICON_PX], which applies
///   the launcher mask) — keyed by package; missing packages are omitted.
/// * `appIcon` — one icon (kept for the traffic analytics page).
///
/// Everything runs on a small background executor; results are posted
/// back on the main looper. Rendered PNGs live in an in-memory LRU
/// (≈4 MB), so re-opening the page is instant.
class AppCatalog(private val context: Context) {
    private val io: ExecutorService = Executors.newFixedThreadPool(2) { r ->
        Thread(r, "aethone-app-catalog").apply { isDaemon = true }
    }
    private val main = Handler(Looper.getMainLooper())
    private val icons = object : LruCache<String, ByteArray>(4 * 1024 * 1024) {
        override fun sizeOf(key: String, value: ByteArray): Int = value.size
    }

    fun installedApps(result: MethodChannel.Result) = run(result) { listApps() }

    fun appIcons(packages: List<String>, sizePx: Int?, result: MethodChannel.Result) =
        run(result) {
            val px = (sizePx ?: ICON_PX).coerceIn(32, 192)
            val out = HashMap<String, ByteArray>(packages.size)
            for (pkg in packages.distinct().take(MAX_BATCH)) {
                val png = iconPng(pkg, px) ?: continue
                out[pkg] = png
            }
            out
        }

    fun appIcon(pkg: String, result: MethodChannel.Result) =
        run(result) { iconPng(pkg, ICON_PX) }

    /// Synchronous single icon (callers already off the main thread).
    fun iconPng(pkg: String, px: Int = ICON_PX): ByteArray? {
        if (pkg.isEmpty()) return null
        val key = "$pkg@$px"
        icons.get(key)?.let { return it }
        return try {
            val d = context.packageManager.getApplicationIcon(pkg)
            val png = render(d, px)
            icons.put(key, png)
            png
        } catch (_: Exception) {
            null // uninstalled meanwhile / no icon — the UI keeps its placeholder
        }
    }

    private fun listApps(): List<Map<String, Any>> {
        val pm = context.packageManager
        val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return pm.queryIntentActivities(launcher, 0)
            .asSequence()
            .map { it.activityInfo.applicationInfo }
            .filter { it.packageName != context.packageName }
            .distinctBy { it.packageName }
            .map { info ->
                mapOf<String, Any>(
                    "package" to info.packageName,
                    "label" to (pm.getApplicationLabel(info)?.toString() ?: info.packageName),
                    "system" to ((info.flags and android.content.pm.ApplicationInfo.FLAG_SYSTEM) != 0),
                )
            }
            .sortedBy { (it["label"] as String).lowercase() }
            .toList()
    }

    private fun render(d: Drawable, px: Int): ByteArray {
        val bmp: Bitmap = if (d is BitmapDrawable && d.bitmap != null &&
            d.bitmap.width == px && d.bitmap.height == px
        ) {
            d.bitmap
        } else {
            val b = Bitmap.createBitmap(px, px, Bitmap.Config.ARGB_8888)
            val c = Canvas(b)
            // AdaptiveIconDrawable (API 26+) draws its layers through the
            // device's launcher mask inside these bounds.
            d.setBounds(0, 0, px, px)
            d.draw(c)
            b
        }
        val out = ByteArrayOutputStream(8 * 1024)
        bmp.compress(Bitmap.CompressFormat.PNG, 100, out)
        if (bmp !== (d as? BitmapDrawable)?.bitmap) bmp.recycle()
        return out.toByteArray()
    }

    private fun <T> run(result: MethodChannel.Result, block: () -> T) {
        io.execute {
            try {
                val v = block()
                main.post { result.success(v) }
            } catch (t: Throwable) {
                Log.w(TAG, "app catalog call failed", t)
                main.post { result.error("app-catalog", t.message ?: t.javaClass.simpleName, null) }
            }
        }
    }

    companion object {
        private const val TAG = "AethoneAppCatalog"
        const val ICON_PX = 96
        const val MAX_BATCH = 48
    }
}
