package com.chakcaad.aethone.fox

/// Manifest-signing public keys pinned in RELEASE builds.
///
/// EMPTY ON PURPOSE (Milestone 1): no production key exists yet. With an
/// empty set every manifest fails with UNKNOWN_KEY, so a release build can
/// never install a core even if the feature flag were flipped. The owner
/// generates two P-256 keys offline (AETHONE-fox-core keys/README.md), and the
/// two `FoxPinnedKey(keyId, spkiBase64)` lines are added here in a reviewed
/// commit: index 0 = active, index 1 = standby (rotation target).
///
/// The debug PoC (src/debug) passes its own TEST keys explicitly; those never
/// reach a release build.
object FoxPinnedKeys {
    val RELEASE: List<FoxPinnedKey> = emptyList()

    /// Compiled-in revocations (keys known to be compromised at build time).
    /// Revocations learned from signed manifests are persisted separately by
    /// FoxCoreStore and are unioned with this set.
    val REVOKED: Set<String> = emptySet()

    /// host<->core ABI levels this app can drive.
    val SUPPORTED_CORE_API: Set<Int> = setOf(1)
}
