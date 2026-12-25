package com.chakcaad.aethone.fox

import java.io.File

/// M3 — the Fox core is BUNDLED in the APK like the other engines
/// (owner decision 2026-12-25): `lib/<abi>/libfoxcore.so`, staged at build
/// time from the sha256-pinned `android/fox-core.lock` by
/// `scripts/stage-fox-core.sh`. No download, no manifest, no runtime
/// signature check, no on-device core store.
///
/// Integrity: the library is covered by the APK signature, which
/// PackageManager verifies at install/update; with `useLegacyPackaging` it is
/// extracted by the system into the read-only `nativeLibraryDir` (not
/// writable by the app's uid). The exact bytes are pinned at build time
/// (lock file sha256) and re-checked by the CI packaging gate. A runtime
/// re-hash would only re-check what the system already guarantees, so the
/// remaining runtime checks are the cheap contract checks below.
///
/// Pure JVM (unit-tested); the Android caller passes nativeLibraryDir.
object FoxBundledCore {
    /// `System.loadLibrary(LIB_NAME)` → `libfoxcore.so`.
    const val LIB_NAME = "foxcore"
    const val FILE_NAME = "lib$LIB_NAME.so"

    /// JNI/C contract the app was built against (AETHONE-fox-core core_api).
    const val EXPECTED_CORE_API = 1

    /// The version string the pinned core reports (`FoxVersion()`); it must
    /// match `android/fox-core.lock` (FoxBundledCoreTest checks the lock).
    const val EXPECTED_VERSION = "0.1.0-poc"

    /// Whether a NON-debuggable (release) build may turn Fox on.
    ///
    /// FALSE on purpose: the pinned core is the M1 proof of concept — it only
    /// runs an authenticated loopback SOCKS5 listener and does NOT talk to
    /// Mozilla yet (no Firefox Account, no Guardian, no MASQUE). Exposing it
    /// to users as a working engine would be dishonest. Flip to true only in
    /// the change that bundles a core with the real protocol, together with
    /// the UI + engine wiring and its device acceptance.
    const val RELEASE_READY = false

    sealed class Located {
        data class Present(val file: File) : Located()
        /// Not packaged in this build (e.g. a local build without staging).
        data class Missing(val detail: String) : Located()
    }

    /// Where the system extracted the core for this install.
    fun locate(nativeLibraryDir: String?): Located {
        if (nativeLibraryDir.isNullOrEmpty()) return Located.Missing("no nativeLibraryDir")
        val f = File(nativeLibraryDir, FILE_NAME)
        return if (f.isFile) Located.Present(f) else Located.Missing("$FILE_NAME not packaged in this build ($nativeLibraryDir)")
    }

    /// Contract check right after System.loadLibrary: null = OK, else
    /// "<E_CODE>: detail" (FoxFailurePolicy codes).
    fun contractProblem(api: Int, version: String?): String? = when {
        api != EXPECTED_CORE_API -> "${FoxFailurePolicy.E_API}: core_api $api != expected $EXPECTED_CORE_API"
        version != EXPECTED_VERSION -> "${FoxFailurePolicy.E_API}: core version $version != expected $EXPECTED_VERSION"
        else -> null
    }
}
