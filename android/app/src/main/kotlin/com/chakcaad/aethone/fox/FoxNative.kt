package com.chakcaad.aethone.fox

import java.io.File

/// JNI surface of libfoxcore.so (AETHONE-fox-core cmd/libfoxcore/jni.c,
/// core_api 1). Loaded ONLY inside the ":fox" process by [FoxCoreService].
///
/// M3: the core is bundled (`lib/<abi>/libfoxcore.so`), so it is loaded by
/// name with System.loadLibrary from the app's nativeLibraryDir — the same
/// way zeptun-jni is loaded — never from a path in app data. A Go runtime
/// cannot be unloaded, so a process loads it at most once.
object FoxNative {
    @Volatile
    var loadedPath: String? = null
        private set

    /// Loads the bundled core once per process. [file] is the located
    /// library (for diagnostics; the linker resolves it by name).
    @Synchronized
    fun loadBundled(file: File) {
        if (loadedPath != null) return
        System.loadLibrary(FoxBundledCore.LIB_NAME)
        loadedPath = file.absolutePath
    }

    /// HOST tests only (FoxNativeHostSmokeTest): a host build of the core.
    @Synchronized
    fun loadForHostTest(file: File) {
        if (loadedPath != null) return
        System.load(file.absolutePath)
        loadedPath = file.absolutePath
    }

    @JvmStatic external fun nativeVersion(): String
    @JvmStatic external fun nativeApiLevel(): Int
    @JvmStatic external fun nativeStart(configJson: String): String
    @JvmStatic external fun nativeStop(): String
    @JvmStatic external fun nativeStatus(): String
}
