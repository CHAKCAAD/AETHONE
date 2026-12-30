package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/// M4.6.2 — the build-time Fox core channel (release vs debug-only dev-api2):
/// the two FoxCoreBuildPin sources equal their lock files, the channels can
/// never be confused, there is no fallback between the cores, and the release
/// build can neither select nor accept the dev core. Static + JVM checks; the
/// packaging side is scripts/check_fox_core_apk.py + scripts/stage-fox-core.sh.
class FoxCorePinTest {
    private fun repo(): File {
        var d: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        while (d != null) {
            if (File(d, "android/fox-core.lock").isFile) return d
            d = d.parentFile
        }
        throw AssertionError("repository root not found above ${System.getProperty("user.dir")}")
    }

    private class Lock(f: File) {
        val lines = f.readLines().map { it.trim() }.filter { it.isNotEmpty() && !it.startsWith("#") }
        val kv = lines.filter { '=' in it }.associate { it.substringBefore('=') to it.substringAfter('=') }
        val abis = lines.filter { '=' !in it }.map { it.split(Regex("\\s+")) }.associate { it[0] to it[1] }
    }

    private val app get() = File(repo(), "android/app")
    private fun pinSource(channel: String) = File(app, "src/foxcore-$channel/kotlin/com/chakcaad/aethone/fox/FoxCoreBuildPin.kt").readText()

    /// The dev pin as data, parsed from its source file (this JVM is compiled
    /// with the release pin, like every release build).
    private fun devPinFromSource(): FoxCorePin {
        val s = pinSource("dev-api2")
        fun str(k: String) = Regex("""$k = "([^"]*)"""").find(s)!!.groupValues[1]
        val sha = Regex(""""([a-z0-9_-]+)" to "([0-9a-f]{64})"""").findAll(s).associate { it.groupValues[1] to it.groupValues[2] }
        assertTrue(s.contains("channel = FoxCorePin.CHANNEL_DEV_API2"))
        assertTrue(s.contains("debugOnly = true"))
        assertTrue(s.contains("FoxCoreStatus.CAP_SESSION_EXCHANGE") && s.contains("FoxCoreStatus.CAP_SESSION_END") && s.contains("FoxCoreStatus.CAP_CREDENTIAL_ACK"))
        return FoxCorePin(FoxCorePin.CHANNEL_DEV_API2, str("version"), 2,
            setOf(FoxCoreStatus.CAP_CREDENTIAL_ACK, FoxCoreStatus.CAP_SESSION_EXCHANGE, FoxCoreStatus.CAP_SESSION_END), str("sourceCommit"), sha, true)
    }

    @Test fun releasePinEqualsTheReleaseLock() {
        val l = Lock(File(repo(), "android/fox-core.lock"))
        val p = FoxCorePin.RELEASE
        assertEquals("release", l.kv["mode"])
        assertEquals(l.kv["version"], p.version)
        assertEquals(l.kv["source_commit"], p.sourceCommit)
        assertEquals(l.kv["capabilities"]!!.split(',').toSet(), p.capabilities)
        assertEquals(l.abis, p.sha256)
        assertFalse(p.debugOnly)
        assertFalse("the release core has no browser sign-in", p.browserSignIn)
        // this JVM (like every release/profile build) is compiled with the release pin
        assertEquals(FoxCorePin.RELEASE, FoxCoreBuildPin.PIN)
        assertTrue(pinSource("release").contains("val PIN: FoxCorePin = FoxCorePin.RELEASE"))
    }

    @Test fun devPinEqualsTheDevLock() {
        val l = Lock(File(repo(), "android/fox-core.dev-api2.lock"))
        val p = devPinFromSource()
        assertEquals("dev-api2-debug-only", l.kv["mode"])
        assertEquals(l.kv["version"], p.version)
        assertEquals("c31813c4151c1989beb9265887ac6cf6160ff781", l.kv["source_commit"])
        assertEquals(l.kv["source_commit"], p.sourceCommit)
        assertEquals("52690545443", l.kv["build_run"])
        assertEquals("01d3be259c005e7ad7849dfca8c9bcc575dcb6da", l.kv["build_tree"])
        assertEquals(l.kv["capabilities"]!!.split(',').toSet(), p.capabilities)
        assertEquals(l.abis, p.sha256)
        assertEquals(setOf("arm64-v8a", "armeabi-v7a", "x86_64"), p.sha256.keys)
        assertTrue(p.browserSignIn)
        // the per-ABI bytes are the CI run's SHA256SUMS (and the M4.6.2 local reproduction)
        assertEquals("6d935fa6e121405b11e1de67aa9dedf68da5cd3bf5c2822836cc1c1da9c88465", p.sha256["arm64-v8a"])
        assertEquals("1e01eee62caa9ed8e926634126ebc21f992c8a7a15ee126f82f72dd7505f988f", p.sha256["armeabi-v7a"])
        assertEquals("23d12f7b51419b894546c9a185313a907f0d66c99bb3ecdffc5df993dbf77f1a", p.sha256["x86_64"])
    }

    @Test fun channelsCanNeverBeConfused() {
        val d = devPinFromSource(); val r = FoxCorePin.RELEASE
        assertNotEquals(d.version, r.version)
        assertNotEquals(d.sourceCommit, r.sourceCommit)
        for (abi in r.sha256.keys) assertNotEquals(abi, d.sha256[abi], r.sha256[abi])
        val rl = File(repo(), "android/fox-core.lock").readText(); val dl = File(repo(), "android/fox-core.dev-api2.lock").readText()
        for (h in d.sha256.values) assertFalse("dev bytes in the release lock", rl.contains(h))
        for (h in r.sha256.values) assertFalse("release bytes in the dev lock", dl.contains(h))
        // a non-release channel is debug-only by construction
        val bad = runCatching { d.copy(debugOnly = false) }
        assertTrue(bad.isFailure)
        assertTrue(runCatching { r.copy(channel = "nightly") }.isFailure)
    }

    @Test fun noFallbackBetweenTheCores() {
        val d = devPinFromSource(); val r = FoxCorePin.RELEASE
        val relCaps = listOf(FoxCoreStatus.CAP_CREDENTIAL_ACK)
        val devCaps = listOf(FoxCoreStatus.CAP_CREDENTIAL_ACK, FoxCoreStatus.CAP_SESSION_EXCHANGE, FoxCoreStatus.CAP_SESSION_END)
        // each build accepts exactly its own core
        assertNull(FoxBundledCore.contractProblem(2, r.version, relCaps, pin = r, debuggable = false))
        assertNull(FoxBundledCore.contractProblem(2, d.version, devCaps, pin = d, debuggable = true))
        // dev build + release core → refused (no silent fallback to the old core)
        assertTrue(FoxBundledCore.contractProblem(2, r.version, relCaps, pin = d, debuggable = true)!!.contains("no fallback"))
        // release build + dev core → refused
        assertTrue(FoxBundledCore.contractProblem(2, d.version, devCaps, pin = r, debuggable = false)!!.startsWith(FoxFailurePolicy.E_API))
        // a dev core that lost the sign-in capabilities is not the pinned dev core
        assertTrue(FoxBundledCore.contractProblem(2, d.version, relCaps, pin = d, debuggable = true)!!.contains("session_e"))
        // the dev pin in a NON-debuggable process is refused whatever the library reports
        assertTrue(FoxBundledCore.contractProblem(2, d.version, devCaps, pin = d, debuggable = false)!!.contains("debug-only"))
        // the default pin of contractProblem is still the release pin (old callers unchanged)
        assertNull(FoxBundledCore.contractProblem(2, r.version, relCaps))
        assertTrue(FoxBundledCore.contractProblem(2, d.version, devCaps)!!.startsWith(FoxFailurePolicy.E_API))
        // a missing core is E_NO_CORE, never "try the other one"
        assertTrue(FoxBundledCore.locate("/nonexistent") is FoxBundledCore.Located.Missing)
    }

    @Test fun buildSelectsTheDevPinOnlyForDebugAndRefusesReleaseTasks() {
        val g = File(app, "build.gradle.kts").readText()
        assertTrue(g.contains("""getByName("debug") {"""))
        assertTrue(g.contains("""kotlin.srcDir("src/foxcore-${'$'}foxCoreChannel/kotlin")"""))
        assertTrue(g.contains("""if (foxDevCore) jniLibs.srcDir("src/foxcore-dev-api2/jniLibs")"""))
        assertTrue("release/profile always compile the release pin", g.contains("""matching { it.name == "release" || it.name == "profile" }.configureEach {
            kotlin.srcDir("src/foxcore-release/kotlin")"""))
        assertTrue(g.contains("foxCoreChannel=dev-api2 is debug-only: refusing a release/profile build"))
        assertTrue("no other source set ever names the dev directory", Regex("foxcore-dev-api2").findAll(g).count() <= 6)
        assertFalse("main never compiles a FoxCoreBuildPin", File(app, "src/main/kotlin/com/chakcaad/aethone/fox/FoxCoreBuildPin.kt").exists())
        // FoxCoreService passes the build-time pin + debuggable to the contract
        val svc = File(app, "src/main/kotlin/com/chakcaad/aethone/fox/FoxCoreService.kt").readText()
        assertTrue(svc.contains("pin = FoxCoreBuildPin.PIN, debuggable = debuggable"))
        // the dev core is never staged into src/main
        val stage = File(repo(), "scripts/stage-fox-core.sh").readText()
        assertTrue(stage.contains("""JL="${'$'}{FOX_JNILIBS:-${'$'}ROOT/android/app/src/foxcore-dev-api2/jniLibs}""""))
        assertTrue(File(repo(), ".gitignore").readText().contains("/android/app/src/foxcore-dev-api2/jniLibs/"))
    }
}
