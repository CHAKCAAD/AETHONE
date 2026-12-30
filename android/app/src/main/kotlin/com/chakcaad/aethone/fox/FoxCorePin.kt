package com.chakcaad.aethone.fox

/// M4.6.2 — which Fox core THIS build packages, decided at BUILD time.
///
/// Two channels exist:
///  * `release`  — the attested prerelease pinned in `android/fox-core.lock`
///    (0.2.0-guardian.1, rev 2.1). The ONLY channel a release/profile build
///    can have (build.gradle.kts adds `src/foxcore-release` to them, always).
///  * `dev-api2` — the unreleased Core API 2 rev 2.2 + rev 2.3-draft core
///    pinned in `android/fox-core.dev-api2.lock` (CI run artifact, exact
///    source commit + per-ABI sha256). Selected ONLY for the debug build type
///    with `-PfoxCoreChannel=dev-api2`; [debugOnly] = a non-debuggable process
///    refuses it at load even if it were ever packaged.
///
/// The build selects ONE `FoxCoreBuildPin` source file (src/foxcore-<channel>/
/// kotlin); there is no runtime switch, no second library name, and no
/// fallback: the loaded core must report exactly [version], [coreApi] and
/// every capability in [capabilities], or the load fails (E_API). A missing
/// core is E_NO_CORE — never "use the other one".
data class FoxCorePin(
    val channel: String,
    val version: String,
    val coreApi: Int,
    val capabilities: Set<String>,
    /// AETHONE-fox-core commit whose tree produced the bytes.
    val sourceCommit: String,
    /// abi -> sha256 of lib/<abi>/libfoxcore.so (the lock's bytes).
    val sha256: Map<String, String>,
    val debugOnly: Boolean,
) {
    init {
        require(channel == CHANNEL_RELEASE || channel == CHANNEL_DEV_API2) { "unknown Fox core channel" }
        require(Regex("^[0-9a-f]{40}$").matches(sourceCommit)) { "source commit" }
        require(sha256.values.all { Regex("^[0-9a-f]{64}$").matches(it) }) { "sha256" }
        require(channel == CHANNEL_RELEASE || debugOnly) { "a non-release channel is always debug-only" }
    }

    /// One line for logs, the diagnostics map and the build report (no secret).
    fun describe(): String = "fox-core channel=$channel version=$version core_api=$coreApi source=${sourceCommit.take(12)} caps=${capabilities.sorted().joinToString(",")}"

    /// Whether this pinned core implements the browser sign-in exchange
    /// (rev 2.2 session_exchange + rev 2.3 draft session_end + credential_ack).
    val browserSignIn: Boolean
        get() = capabilities.containsAll(setOf(FoxCoreStatus.CAP_SESSION_EXCHANGE, FoxCoreStatus.CAP_SESSION_END, FoxCoreStatus.CAP_CREDENTIAL_ACK))

    companion object {
        const val CHANNEL_RELEASE = "release"
        const val CHANNEL_DEV_API2 = "dev-api2"

        /// The release pin, built from the constants the release lock is
        /// checked against (FoxBundledCoreTest, scripts/stage-fox-core.sh).
        val RELEASE = FoxCorePin(
            channel = CHANNEL_RELEASE,
            version = FoxBundledCore.EXPECTED_VERSION,
            coreApi = FoxBundledCore.EXPECTED_CORE_API,
            capabilities = FoxBundledCore.REQUIRED_CAPABILITIES,
            sourceCommit = "2ebf39d65e3ea5a724ba1bde4d78ccfa484f7ef4",
            sha256 = mapOf(
                "arm64-v8a" to "77ee3d8fb048c86a40e5ee2734a957fd4c7850fe3c85fa81f1e170564ba86893",
                "armeabi-v7a" to "93a86db1713d2bb0954ffc39458e5e1d5639e7faacf51dc5a2622e794eac08d1",
                "x86_64" to "305aab30ae9f3de6ccc3fe5b6c92d868518a75ab1ba7b481dcdefd14c00f14ee",
            ),
            debugOnly = false,
        )
    }
}
