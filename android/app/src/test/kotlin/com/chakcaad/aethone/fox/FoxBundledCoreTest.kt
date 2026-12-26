package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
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

    @Test fun lockMatchesTheKotlinExpectations() {
        val lines = lockFile().readLines().map { it.trim() }.filter { it.isNotEmpty() && !it.startsWith("#") }
        val kv = lines.filter { '=' in it }.associate { it.substringBefore('=') to it.substringAfter('=') }
        assertEquals(FoxBundledCore.EXPECTED_VERSION, kv["version"])
        assertEquals(FoxBundledCore.EXPECTED_CORE_API.toString(), kv["core_api"])
        assertTrue(Regex("[0-9a-f]{40}").matches(kv["source_commit"] ?: ""))
        val abis = lines.filter { '=' !in it }.map { it.split(Regex("\\s+")) }
        assertEquals("the three app ABIs", setOf("arm64-v8a", "armeabi-v7a", "x86_64"), abis.map { it[0] }.toSet())
        for (a in abis) {
            assertEquals(a.toString(), 4, a.size)
            assertTrue(a[1], Regex("[0-9a-f]{64}").matches(a[1]))
            assertTrue(a[2].toLong() in 1_000_000L..32_000_000L)
            assertTrue(a[3], a[3].startsWith("https://github.com/CHAKCAAD/AETHONE-fox-core/releases/download/"))
            assertTrue("url names its ABI", a[3].endsWith("-${a[0]}.so"))
        }
        assertEquals("device-tested arm64 bytes (P1.5)", "81e0addc0783f3c3c11c53068dd7159d83d5301a335d83ed49889232d715e01f", abis.first { it[0] == "arm64-v8a" }[1])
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
        assertNull(FoxBundledCore.contractProblem(1, "0.1.0-poc"))
        // M4 S1: core_api 2 is a superset of 1 and is accepted (version still pinned)
        assertNull(FoxBundledCore.contractProblem(2, "0.1.0-poc"))
        for (bad in listOf(0, 3, -1, 99)) assertTrue("api $bad", FoxBundledCore.contractProblem(bad, "0.1.0-poc")!!.startsWith(FoxFailurePolicy.E_API))
        assertNotNull("version stays pinned for api 2 too", FoxBundledCore.contractProblem(2, "0.2.0-m4.dev"))
        assertTrue(FoxBundledCore.contractProblem(1, "0.2.0")!!.startsWith(FoxFailurePolicy.E_API))
        assertNotNull(FoxBundledCore.contractProblem(1, null))
        assertEquals("a contract problem is a load failure", FoxFailure.LOAD_FAILED, FoxFailurePolicy.classify(FoxBundledCore.contractProblem(1, "x"), false, null))
    }
}
