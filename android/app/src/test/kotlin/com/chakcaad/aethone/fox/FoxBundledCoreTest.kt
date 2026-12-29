package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/// M3 bundled core: the pinned lock file and the Kotlin expectations agree,
/// and the runtime locate/contract checks. JVM only — packaging into the APK
/// is checked by the CI gate, loading by the device acceptance.
class FoxBundledCoreTest {
    @get:Rule val tmp = TemporaryFolder()

    private fun lockFile(): File {
        var d: File? = File(System.getProperty("user.dir") ?: ".").absoluteFile
        while (d != null) {
            listOf(File(d, "android/fox-core.lock"), File(d, "fox-core.lock")).firstOrNull { it.isFile }?.let { return it }
            d = d.parentFile
        }
        throw AssertionError("android/fox-core.lock not found above ${System.getProperty("user.dir")}")
    }

    private class Lock(f: File) {
        val lines = f.readLines().map { it.trim() }.filter { it.isNotEmpty() && !it.startsWith("#") }
        val kv = lines.filter { '=' in it }.associate { it.substringBefore('=') to it.substringAfter('=') }
        val abis = lines.filter { '=' !in it }.map { it.split(Regex("\\s+")) }
    }

    /// M4.2 reference bytes of 0.2.0-guardian.1 (source 2ebf39d, reproducible,
    /// fox-core .github/fox-core-expected/0.2.0-guardian.1).
    private val reference = mapOf(
        "arm64-v8a" to ("77ee3d8fb048c86a40e5ee2734a957fd4c7850fe3c85fa81f1e170564ba86893" to 11652696L),
        "armeabi-v7a" to ("93a86db1713d2bb0954ffc39458e5e1d5639e7faacf51dc5a2622e794eac08d1" to 11677476L),
        "x86_64" to ("305aab30ae9f3de6ccc3fe5b6c92d868518a75ab1ba7b481dcdefd14c00f14ee" to 12559576L),
    )

    @Test fun lockMatchesTheKotlinExpectations() {
        val l = Lock(lockFile())
        assertEquals("2", l.kv["lock_format"])
        assertEquals("release", l.kv["mode"])
        assertEquals(FoxBundledCore.EXPECTED_VERSION, l.kv["version"])
        assertEquals(FoxBundledCore.EXPECTED_CORE_API.toString(), l.kv["core_api"])
        assertTrue(l.kv["capabilities"]!!.split(',').containsAll(FoxBundledCore.REQUIRED_CAPABILITIES))
        assertEquals("2ebf39d65e3ea5a724ba1bde4d78ccfa484f7ef4", l.kv["source_commit"])
        assertTrue(Regex("[0-9a-f]{40}").matches(l.kv["build_commit"] ?: ""))
        assertTrue(Regex("[1-9][0-9]*").matches(l.kv["build_run"] ?: ""))
        assertEquals("CHAKCAAD/AETHONE-fox-core", l.kv["attest_repo"])
        assertEquals("CHAKCAAD/AETHONE-fox-core/.github/workflows/release-core.yml", l.kv["attest_signer_workflow"])
        assertEquals("the three app ABIs", reference.keys, l.abis.map { it[0] }.toSet())
        val v = FoxBundledCore.EXPECTED_VERSION
        for (a in l.abis) {
            assertEquals(a.toString(), 4, a.size)
            assertEquals("${a[0]} = the M4.2 reference bytes", reference[a[0]], a[1] to a[2].toLong())
            assertEquals("https://github.com/CHAKCAAD/AETHONE-fox-core/releases/download/v$v/libfoxcore-$v-${a[0]}.so", a[3])
        }
        assertTrue("never the PoC", l.abis.none { it[1] == "81e0addc0783f3c3c11c53068dd7159d83d5301a335d83ed49889232d715e01f" })
    }

    /// The TEMPORARY ci-artifact lock (if present) may change WHERE the bytes
    /// come from, never WHICH bytes: same version/api/capabilities/hashes.
    @Test fun temporaryCiArtifactLockPinsTheSameBytes() {
        val f = File(lockFile().parentFile, "fox-core.ci-artifact.lock")
        if (!f.isFile) return
        val t = Lock(f)
        val r = Lock(lockFile())
        assertEquals("ci-artifact-temporary", t.kv["mode"])
        for (k in listOf("lock_format", "version", "core_api", "capabilities", "source_commit", "attest_repo", "attest_signer_workflow")) assertEquals(k, r.kv[k], t.kv[k])
        assertEquals(r.abis.map { it.take(3) }.toSet(), t.abis.map { it.take(3) }.toSet())
        for (a in t.abis) assertEquals("ci-artifact:fox-core-release-candidate/libfoxcore-${t.kv["version"]}-${a[0]}.so", a[3])
    }

    @Test fun locate() {
        assertTrue(FoxBundledCore.locate(null) is FoxBundledCore.Located.Missing)
        assertTrue(FoxBundledCore.locate("") is FoxBundledCore.Located.Missing)
        val dir = tmp.newFolder("lib", "arm64")
        val m = FoxBundledCore.locate(dir.path)
        assertTrue(m is FoxBundledCore.Located.Missing && m.detail.contains("not packaged"))
        File(dir, "libfoxcore.so").writeBytes(byteArrayOf(0x7f, 'E'.code.toByte(), 'L'.code.toByte(), 'F'.code.toByte()))
        val p = FoxBundledCore.locate(dir.path)
        assertEquals(File(dir, "libfoxcore.so"), (p as FoxBundledCore.Located.Present).file)
        File(dir, "libfoxcore.so").delete(); File(dir, "libfoxcore.so").mkdir()
        assertTrue("a directory is not the library", FoxBundledCore.locate(dir.path) is FoxBundledCore.Located.Missing)
    }

    @Test fun contract() {
        val v = FoxBundledCore.EXPECTED_VERSION
        val caps = listOf(FoxCoreStatus.CAP_CREDENTIAL_ACK)
        assertEquals("0.2.0-guardian.1", v)
        assertNull(FoxBundledCore.contractProblem(2, v, caps))
        assertNull(FoxBundledCore.contractProblem(2, v, caps + "future_cap"))
        // M4.5: a harness core is accepted only where the caller allows it (debuggable)
        assertTrue(FoxBundledCore.contractProblem(2, v, caps + FoxBundledCore.CAP_TEST_HARNESS)!!.contains("test-harness"))
        assertTrue(FoxBundledCore.contractProblem(2, v, caps + FoxBundledCore.CAP_TEST_HARNESS, allowHarness = false)!!.startsWith(FoxFailurePolicy.E_API))
        assertNull(FoxBundledCore.contractProblem(2, v, caps + FoxBundledCore.CAP_TEST_HARNESS, allowHarness = true))
        // M4.3: the core_api-1 PoC is refused whatever it reports
        assertTrue(FoxBundledCore.contractProblem(1, "0.1.0-poc", null)!!.startsWith(FoxFailurePolicy.E_API))
        assertTrue(FoxBundledCore.contractProblem(1, v, caps)!!.contains("pinned 2"))
        assertTrue(FoxBundledCore.contractProblem(2, "0.1.0-poc", caps)!!.contains("version"))
        assertTrue(FoxBundledCore.contractProblem(2, "0.2.0-m4.dev", caps)!!.contains("version"))
        // a 2.0 core (no capability) is not the pinned core
        assertTrue(FoxBundledCore.contractProblem(2, v, emptyList())!!.contains("credential_ack"))
        assertTrue(FoxBundledCore.contractProblem(2, v, null)!!.contains("unreadable"))
        for (bad in listOf(0, 3, -1, 99)) assertTrue("api $bad", FoxBundledCore.contractProblem(bad, v, caps)!!.startsWith(FoxFailurePolicy.E_API))
        assertEquals("a contract problem is a load failure", FoxFailure.LOAD_FAILED, FoxFailurePolicy.classify(FoxBundledCore.contractProblem(1, "x", null), false, null))
    }

    /// JNI NULL / garbage / ok-not-true replies are never success (FoxCoreService.json).
    @Test fun coreReplyOkOnlyForALiteralOkTrueObject() {
        assertTrue(FoxIpc.coreReplyOk("""{"ok":true,"state":"stopped"}"""))
        for (bad in listOf(null, "", "{", "[]", "null", "true", """{"ok":"true"}""", """{"ok":1}""", """{"state":"running"}""", """{"ok":false}""", "x".repeat(70_000))) {
            assertFalse("'${bad?.take(20)}'", FoxIpc.coreReplyOk(bad))
        }
        assertNull(FoxIpc.coreReplyOkField(null))
        assertEquals(false, FoxIpc.coreReplyOkField("""{"ok":false}"""))
    }
}
