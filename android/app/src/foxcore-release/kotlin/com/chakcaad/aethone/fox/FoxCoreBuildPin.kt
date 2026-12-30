package com.chakcaad.aethone.fox

/// M4.6.2 build-time Fox core identity — RELEASE channel.
///
/// This file is compiled into EVERY release and profile build and into debug
/// builds unless `-PfoxCoreChannel=dev-api2` (android/app/build.gradle.kts).
/// Its twin src/foxcore-dev-api2/.../FoxCoreBuildPin.kt can never be in a
/// release build. Values: android/fox-core.lock (FoxCorePinTest checks).
object FoxCoreBuildPin {
    val PIN: FoxCorePin = FoxCorePin.RELEASE
}
