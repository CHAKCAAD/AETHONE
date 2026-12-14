package com.chakcaad.aethone

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel

/// Holds the `aethone/engine` MethodChannel so the VPN service (which can
/// outlive individual Flutter engine lifetimes) can push tunnel events to
/// Dart whenever an engine is attached. Everything runs on the main thread —
/// MethodChannel is not thread-safe.
object EngineBridge {
    @Volatile
    var channel: MethodChannel? = null

    /// Battery 2.4: tunnel events also come from non-main threads (onRevoke
    /// runs on a binder thread, a deferred stop on its stop thread); the
    /// MethodChannel is main-thread only, so those hop to the main looper.
    fun emit(args: Map<String, Any?>) {
        onMain { channel?.invokeMethod("onTunnelEvent", args) }
    }

    /// v4.41 (owner round 17, item 12) — a DIRECT method call on the
    /// engine channel (the notification's «قطع اتصال» action arrives as
    /// `onNotificationDisconnect`, exactly like the desktop tray's
    /// `onTrayToggleConnection`).
    fun invoke(method: String, args: Map<String, Any?>) {
        onMain { channel?.invokeMethod(method, args) }
    }

    private fun onMain(block: () -> Unit) {
        val main = Looper.getMainLooper()
        if (Looper.myLooper() == main) block() else Handler(main).post(block)
    }
}
