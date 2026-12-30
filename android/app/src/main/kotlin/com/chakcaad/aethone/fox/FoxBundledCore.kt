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

    /// core_api of the core PINNED in `android/fox-core.lock` (the bytes this
    /// APK bundles). FoxBundledCoreTest checks it against the lock.
    const val EXPECTED_CORE_API = 2

    /// M4 S1: the core_api levels this app can drive. core_api 2 is a strict
    /// superset of 1 (docs CORE-API-2 §1): every api-1 config means
    /// `mode:"direct"`, every api-1 reply field keeps its meaning. So an api-2
    /// core is accepted and direct mode keeps working unchanged; the api-2
    /// entry points (refresh, take-credential) are only ever called when the
    /// LOADED core reports >= [GUARDIAN_MIN_API] ([guardianCallProblem]).
    val SUPPORTED_CORE_APIS: Set<Int> = setOf(1, 2)

    /// First core_api with guardian mode, FoxRefresh and FoxTakeCredential.
    const val GUARDIAN_MIN_API = 2

    /// The version string the pinned core reports (`FoxVersion()`); it must
    /// match `android/fox-core.lock` (FoxBundledCoreTest checks the lock).
    const val EXPECTED_VERSION = "0.2.0-guardian.1"

    /// M4.3: capabilities the pinned core MUST report in its Status
    /// (`capabilities`, CORE-API-2 §9.1); the lock records them as
    /// `capabilities=`. A library without them is not the pinned one.
    val REQUIRED_CAPABILITIES: Set<String> = setOf(FoxCoreStatus.CAP_CREDENTIAL_ACK)

    /// M4.5: a TEST build of the core (AETHONE-fox-core `-tags foxharness`,
    /// docs/HARNESS-M4.5.md) reports this capability: its control plane and
    /// upstream trust point at a loopback fake Mozilla. Accepted ONLY when the
    /// caller says this is a debuggable build (the emulator rows); a release
    /// build refuses it at load ([contractProblem]), on top of the packaging
    /// gate that only lets a harness core into the dispatch-only emulator job.
    const val CAP_TEST_HARNESS = "test_harness"

    /// Whether a NON-debuggable (release) build may turn Fox on.
    ///
    /// FALSE on purpose: the pinned core 0.2.0-guardian.1 is an EXPERIMENTAL
    /// prerelease ("Experimental — Not for Production", owner decision
    /// 2026-12-28); its Guardian/FxA path has only been exercised against
    /// fakes (no real Mozilla account traffic is authorised). Flip to true
    /// only with the owner's production approval, UI + device acceptance.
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
    ///
    /// M4.3: the APK can only contain the lock's bytes (build-time sha256 +
    /// attestation gate, post-build APK byte compare), so the loaded core must
    /// report EXACTLY the pinned core_api ([EXPECTED_CORE_API]), version
    /// ([EXPECTED_VERSION]) and every [REQUIRED_CAPABILITIES] entry
    /// ([capabilities] = the `capabilities` of its first Status; null = the
    /// Status could not be read). Anything else means a wrong library was
    /// loaded — in particular the core_api-1 PoC (0.1.0-poc) is refused.
    fun contractProblem(
        api: Int,
        version: String?,
        capabilities: Collection<String>?,
        allowHarness: Boolean = false,
        /// M4.6.2: the build-time pin (FoxCoreBuildPin.PIN). Default = the release pin.
        pin: FoxCorePin = FoxCorePin.RELEASE,
        /// M4.6.2: the process is debuggable. A debug-only pin (dev-api2) is
        /// refused without it, whatever the library reports.
        debuggable: Boolean = false,
    ): String? = when {
        pin.debugOnly && !debuggable -> "${FoxFailurePolicy.E_API}: the ${pin.channel} Fox core channel is debug-only; refused in a non-debuggable build"
        api !in SUPPORTED_CORE_APIS -> "${FoxFailurePolicy.E_API}: core_api $api not in supported ${SUPPORTED_CORE_APIS.sorted()}"
        api != pin.coreApi -> "${FoxFailurePolicy.E_API}: core_api $api != pinned ${pin.coreApi}"
        version != pin.version -> "${FoxFailurePolicy.E_API}: core version $version != expected ${pin.version} (channel ${pin.channel}; no fallback to another core)"
        capabilities == null -> "${FoxFailurePolicy.E_API}: core status unreadable (capabilities unknown)"
        !capabilities.containsAll(pin.capabilities) -> "${FoxFailurePolicy.E_API}: core lacks capabilities ${(pin.capabilities - capabilities.toSet()).sorted()}"
        CAP_TEST_HARNESS in capabilities && !allowHarness -> "${FoxFailurePolicy.E_API}: a test-harness core (capability $CAP_TEST_HARNESS) is refused in a non-debuggable build"
        else -> null
    }

    /// Does a core reporting [api] have guardian mode + refresh/take-credential?
    fun guardianCapable(api: Int): Boolean = api >= GUARDIAN_MIN_API && api in SUPPORTED_CORE_APIS

    /// Guard for every api-2-only JNI call ([FoxNative.refresh],
    /// [FoxNative.takeCredential]): null = the loaded core has the entry point,
    /// else "E_IPC/E_UNSUPPORTED: ..." and the JNI symbol is NEVER touched (on an api-1
    /// library it does not exist; JNI would only fail at the first call with
    /// UnsatisfiedLinkError, which must not be mistaken for a load failure).
    fun guardianCallProblem(loaded: Boolean, api: Int, op: String): String? = when {
        !loaded -> "${FoxFailurePolicy.E_IPC}: core not loaded"
        !guardianCapable(api) -> "${FoxFailurePolicy.E_UNSUPPORTED}: $op needs core_api >= $GUARDIAN_MIN_API, loaded core_api $api"
        else -> null
    }
}
