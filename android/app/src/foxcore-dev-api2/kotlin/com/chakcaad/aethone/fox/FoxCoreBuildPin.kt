package com.chakcaad.aethone.fox

/// M4.6.2 build-time Fox core identity — DEV-API2 channel (DEBUG ONLY).
///
/// Compiled ONLY into the debug build type, and only with
/// `-PfoxCoreChannel=dev-api2` (android/app/build.gradle.kts refuses every
/// release/profile task while that property is set). Values must equal
/// android/fox-core.dev-api2.lock (FoxCorePinTest checks): the unreleased
/// Core API 2 rev 2.2 + rev 2.3-draft core of AETHONE-fox-core m4.6.1-auth,
/// CI run 52690545443 artifacts, reproduced locally byte for byte (M4.6.2).
object FoxCoreBuildPin {
    val PIN: FoxCorePin = FoxCorePin(
        channel = FoxCorePin.CHANNEL_DEV_API2,
        version = "0.0.0-ci.15",
        coreApi = 2,
        capabilities = setOf(FoxCoreStatus.CAP_CREDENTIAL_ACK, FoxCoreStatus.CAP_SESSION_EXCHANGE, FoxCoreStatus.CAP_SESSION_END),
        sourceCommit = "c31813c4151c1989beb9265887ac6cf6160ff781",
        sha256 = mapOf(
            "arm64-v8a" to "6d935fa6e121405b11e1de67aa9dedf68da5cd3bf5c2822836cc1c1da9c88465",
            "armeabi-v7a" to "1e01eee62caa9ed8e926634126ebc21f992c8a7a15ee126f82f72dd7505f988f",
            "x86_64" to "23d12f7b51419b894546c9a185313a907f0d66c99bb3ecdffc5df993dbf77f1a",
        ),
        debugOnly = true,
    )
}
