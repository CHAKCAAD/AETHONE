package com.chakcaad.aethone.fox

/// M4.6.1 — may a Fox browser sign-in start in this build, now? Pure JVM.
///
/// Release builds: NEVER. Independent of FoxBundledCore.RELEASE_READY and of
/// the runtime flag: enabling sign-in in a release build needs a separate,
/// explicit owner decision AND a code change here. Belt and braces: the
/// sign-in Activity, its manifest entry and androidx.webkit exist only in
/// the debug source set / debugImplementation, so a release APK has no UI
/// to start one ([uiPresent] false) even if this rule were changed.
object FoxSignInPolicy {
    const val RELEASE_BUILD = "release_build"
    const val FOX_DISABLED = "fox_disabled"
    const val UI_ABSENT = "sign_in_ui_absent"
    const val ACTIVITY_CLASS = "com.chakcaad.aethone.fox.FoxSignInActivity"

    fun refusal(debuggable: Boolean, foxEnabled: Boolean, uiPresent: Boolean): String? = when {
        !debuggable -> RELEASE_BUILD
        !foxEnabled -> FOX_DISABLED
        !uiPresent -> UI_ABSENT
        else -> null
    }
}
