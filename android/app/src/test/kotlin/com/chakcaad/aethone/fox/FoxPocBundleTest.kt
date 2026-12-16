package com.chakcaad.aethone.fox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/// End-to-end (minus network) over a real TEST-signed bundle built with the
/// NDK toolchain: Go-signed manifest verifies with the debug TEST pins, then
/// each ABI's real libfoxcore.so goes through FoxCoreStore.install (size,
/// SHA-256, ELF/ABI, read-only, atomic dir) and verifyForLoad.
/// Enabled with -Dfox.pocbundle=<dir> (e.g. /workspace/work/fox/p11/poc-release-ndk).
class FoxPocBundleTest {
    @get:Rule val tmp = TemporaryFolder()

    /// The store makes version dirs 0500; give TemporaryFolder its write bits back.
    @After fun unlockForCleanup() {
        tmp.root.walkTopDown().forEach { it.setWritable(true, true) }
    }

    @Test fun realBundleVerifiesInstallsAndPassesLoadChecks() {
        val dir = System.getProperty("fox.pocbundle")
        assumeTrue("set -Dfox.pocbundle", dir != null && File(dir, "fox-manifest.json").exists())
        val raw = File(dir, "fox-manifest.json").readBytes()
        val sig = File(dir, "fox-manifest.json.sig").readBytes()
        val verifier = FoxManifestVerifier(FoxDebugKeys.TEST, FoxPinnedKeys.REVOKED, FoxPinnedKeys.SUPPORTED_CORE_API) { 1_797_440_000L }
        for (abi in listOf("arm64-v8a", "armeabi-v7a", "x86_64")) {
            val v = verifier.verify(raw, sig, FoxTrustState(0, emptySet()), FoxDeviceContext(listOf(abi), 29, 8))
            assertEquals(abi, v.artifact.abi)
            val store = FoxCoreStore(tmp.newFolder())
            val part = store.stagingFile(v.manifest.serial, abi).also { it.parentFile.mkdirs() }
            File(dir, "libfoxcore-${v.manifest.version}-$abi.so").copyTo(part)
            store.install(v, part)
            assertEquals(FoxCoreStore.Activation.ACTIVATED, store.activate(false))
            val ok = store.verifyForLoad() as FoxCoreStore.LoadCheck.Ok
            assertTrue(!ok.file.canWrite())
            assertEquals(v.artifact.sha256, ok.entry.sha256)
        }
    }

    @Test fun releasePinsRejectTheTestBundle() {
        val dir = System.getProperty("fox.pocbundle")
        assumeTrue(dir != null && File(dir, "fox-manifest.json").exists())
        val raw = File(dir, "fox-manifest.json").readBytes()
        val sig = File(dir, "fox-manifest.json.sig").readBytes()
        val v = FoxManifestVerifier(FoxPinnedKeys.RELEASE, FoxPinnedKeys.REVOKED, FoxPinnedKeys.SUPPORTED_CORE_API) { 1_797_440_000L }
        val e = runCatching { v.verify(raw, sig, FoxTrustState(0, emptySet()), FoxDeviceContext(listOf("arm64-v8a"), 29, 8)) }.exceptionOrNull()
        assertEquals(FoxVerifyException.Reason.UNKNOWN_KEY, (e as FoxVerifyException).reason)
    }
}
