package com.chakcaad.aethone

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/// Home Look 2 map — the `aethone/location` MethodChannel.
///
/// Privacy contract (mirrors lib/features/home/map/location_provider.dart):
///  * ACCESS_COARSE_LOCATION only — no FINE, no BACKGROUND permission is
///    declared or requested anywhere;
///  * the OS prompt is shown only when Dart calls `request` (after the
///    map's own explained «Allow» dialog) — never at launch;
///  * `current` makes ONE network-provider read (last known if fresh,
///    otherwise a single update with a 10 s ceiling); no listener stays
///    registered, nothing is stored or logged.
/// No Play Services and no plugin: the platform LocationManager only.
class LocationBridge(private val activity: Activity, messenger: BinaryMessenger) {

    companion object {
        const val REQ_LOCATION = 4712
        private const val FRESH_MS = 30 * 60 * 1000L
        private const val TIMEOUT_MS = 10_000L
    }

    private val channel = MethodChannel(messenger, "aethone/location")
    private var pendingRequest: MethodChannel.Result? = null
    private val main = Handler(Looper.getMainLooper())

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "check" -> result.success(access(askedNow = false))
                "request" -> request(result)
                "current" -> current(result)
                else -> result.notImplemented()
            }
        }
    }

    private val manager: LocationManager?
        get() = activity.getSystemService(Context.LOCATION_SERVICE) as? LocationManager

    private fun granted(): Boolean =
        activity.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED

    private fun servicesOn(): Boolean {
        val lm = manager ?: return false
        val on = if (Build.VERSION.SDK_INT >= 28) lm.isLocationEnabled else true
        return on && runCatching {
            lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
        }.getOrDefault(false)
    }

    private fun access(askedNow: Boolean): String {
        if (manager == null) return "unsupported"
        if (!granted()) {
            // After a refused prompt with no rationale left, only the system
            // settings can change it ("don't ask again").
            return if (askedNow &&
                !activity.shouldShowRequestPermissionRationale(
                    Manifest.permission.ACCESS_COARSE_LOCATION,
                )
            ) "deniedForever" else "denied"
        }
        return if (servicesOn()) "granted" else "servicesDisabled"
    }

    private fun request(result: MethodChannel.Result) {
        if (granted()) {
            result.success(access(askedNow = false))
            return
        }
        if (pendingRequest != null) {
            result.success("denied")
            return
        }
        pendingRequest = result
        activity.requestPermissions(
            arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION),
            REQ_LOCATION,
        )
    }

    /// Called from MainActivity.onRequestPermissionsResult.
    fun onPermissionResult(requestCode: Int): Boolean {
        if (requestCode != REQ_LOCATION) return false
        val r = pendingRequest ?: return true
        pendingRequest = null
        r.success(access(askedNow = true))
        return true
    }

    @Suppress("DEPRECATION", "MissingPermission")
    private fun current(result: MethodChannel.Result) {
        val lm = manager
        if (lm == null || !granted() || !servicesOn()) {
            result.success(null)
            return
        }
        val provider = LocationManager.NETWORK_PROVIDER
        val last = runCatching { lm.getLastKnownLocation(provider) }.getOrNull()
        if (last != null && System.currentTimeMillis() - last.time < FRESH_MS) {
            result.success(mapOf("lat" to last.latitude, "lng" to last.longitude))
            return
        }
        var done = false
        fun finish(loc: Location?) {
            if (done) return
            done = true
            val l = loc ?: last
            result.success(l?.let { mapOf("lat" to it.latitude, "lng" to it.longitude) })
        }
        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                lm.removeUpdates(this)
                finish(location)
            }
            override fun onStatusChanged(p: String?, s: Int, e: Bundle?) {}
            override fun onProviderEnabled(p: String) {}
            override fun onProviderDisabled(p: String) {}
        }
        try {
            lm.requestSingleUpdate(provider, listener, Looper.getMainLooper())
        } catch (e: Exception) {
            finish(null)
            return
        }
        main.postDelayed({
            lm.removeUpdates(listener)
            finish(null)
        }, TIMEOUT_MS)
    }
}
