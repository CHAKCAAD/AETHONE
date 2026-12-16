package com.chakcaad.aethone.fox

import java.io.File

/// JNI surface of libfoxcore.so (AETHONE-fox-core cmd/libfoxcore/jni.c,
/// core_api 1). Loaded ONLY inside the ":fox" process by [FoxCoreService],
/// from a file [FoxCoreStore.activeForLoad] has just re-verified. A Go
/// runtime cannot be unloaded, so a process loads at most one core; switching
/// versions means stopping and killing the :fox process.
object FoxNative {
    @Volatile
    var loadedPath: String? = null
        private set

    @Synchronized
    fun load(file: File) {
        val p = file.absolutePath
        val already = loadedPath
        if (already != null) {
            check(already == p) { "a different core is already loaded in this process" }
            return
        }
        System.load(p)
        loadedPath = p
    }

    @JvmStatic external fun nativeVersion(): String
    @JvmStatic external fun nativeApiLevel(): Int
    @JvmStatic external fun nativeStart(configJson: String): String
    @JvmStatic external fun nativeStop(): String
    @JvmStatic external fun nativeStatus(): String
}
