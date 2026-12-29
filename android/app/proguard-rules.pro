# v1.1.0 — hybrid routing. libzeptun-jni.so calls back into the JVM BY NAME:
#   FindClass("dev/zeptun/Zeptun") + GetStaticMethodID("route",
#   "(II[BI[BILjava/lang/String;)I")
# Nothing in Kotlin calls Zeptun.route(), so R8 (on by default for Flutter
# release builds) removed it and nativeStartRouted returned
# ZEPTUN_ERR_INVALID_ARGUMENT (-1) -> "zeptun-start-failed:rc=-1" on every
# hybrid connect. Keep the whole bridge class verbatim.
-keep class dev.zeptun.Zeptun { *; }
-keep class com.chakcaad.aethone.routing.HybridRouter { *; }
# Family Shield (phase 1): libzeptun-jni also resolves BY NAME
#   routeShield (II[BI[BILjava/lang/String;I)I   — route callback + shield verdict
#   revalidate  (II[BI[BILjava/lang/String;I)I   — zeptun_revalidate_flows answer
# and RegisterNatives binds nativeShieldSnapshot / nativeShieldValidate /
# nativeRevalidateFlows / nativeShieldCounter on dev.zeptun.Zeptun (a missing
# native makes the WHOLE RegisterNatives call fail). The keep rule above
# covers the whole class; the targets of the callbacks are kept explicitly
# too so R8 can never inline them away. The CI dexdump gate checks all of it.
-keep class com.chakcaad.aethone.shield.FamilyShield { *; }

# -----------------------------------------------------------------------------
# M4.3 C2 — Fox core JNI surface (docs/FOX-R8.md). libfoxcore.so
# (AETHONE-fox-core cmd/libfoxcore/jni.c) exports STATIC-NAMED JNI symbols
#   Java_com_chakcaad_aethone_fox_FoxNative_<method>
# for nativeVersion, nativeApiLevel, nativeStart, nativeStop, nativeStatus
# (core_api 1), nativeRefresh, nativeTakeCredential (core_api 2) and
# nativeAckCredential (rev 2.1). The JVM binds each `native` method by the
# EXACT class + method name, so R8 must neither rename FoxNative nor rename
# or remove any of its native methods (an api-2 method unused by today's
# code paths must still exist when a newer caller lands).
# The core makes NO calls back into Java/Kotlin (no FindClass /
# GetMethodID / RegisterNatives / JNI_OnLoad in jni.c or the Go sources),
# so nothing else is resolved by name from native code. FoxCoreService and
# the debug FoxPocReceiver are manifest components (kept by AAPT2 rules).
# Scope: this one class, native members only — no wildcard packages.
# The CI job fox-r8 (scripts/fox_r8_check.py) proves it on a real R8 build:
# every Java_* export of the staged libfoxcore.so and every `external fun`
# of FoxNative.kt must be present, NATIVE and unrenamed in classes*.dex.
-keep,includedescriptorclasses class com.chakcaad.aethone.fox.FoxNative {
    native <methods>;
}
