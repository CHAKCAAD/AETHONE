package com.chakcaad.aethone.fox

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.nio.file.Files

/// M3 migration of the dynamic store (JVM on a temp dir that mirrors the
/// real P1.5/M2.0b layout). Not a device test.
class FoxLegacyMigrationTest {
    @get:Rule val tmp = TemporaryFolder()

    @After fun unlock() { tmp.root.walkTopDown().forEach { it.setWritable(true, true); it.setReadable(true, true); it.setExecutable(true, true) } }
    @Before fun notRoot() { assumeTrue("run as non-root", System.getProperty("user.name") != "root") }

    /// The state the Redmi held after P1.5.1: serial 2 active, trust floor 2.
    private val stateJson = """{"active":{"serial":2,"sha256":"81e0addc0783f3c3c11c53068dd7159d83d5301a335d83ed49889232d715e01f","rel_path":"cores/2-81e0addc/arm64-v8a/libfoxcore.so"},"max_serial":2,"revoked_key_ids":["fox-1111111111111111"],"rejected":{"aa":"owner"},"quarantine":{}}"""

    /// Builds noBackupFilesDir with fox/ (dynamic store) + the flag file beside it.
    private fun device(): Pair<File, File> {
        val nb = tmp.newFolder("no_backup")
        val root = File(nb, "fox").apply { mkdirs() }
        File(root, "state.json").writeText(stateJson)
        File(root, "state.json.tmp").writeText("partial")
        val v = File(root, "cores/2-81e0addc/arm64-v8a").apply { mkdirs() }
        File(v, "libfoxcore.so").writeBytes(ByteArray(4096) { 1 })
        File(v, "libfoxcore.so").setWritable(false, false)
        // the store made version dirs 0500
        File(root, "cores/2-81e0addc").setWritable(false, false)
        v.setWritable(false, false)
        File(root, "staging").mkdirs(); File(root, "staging/3-arm64-v8a.part").writeBytes(ByteArray(10))
        File(nb, "fox_enabled.flag").writeText("1")
        return nb to root
    }

    @Test fun movesHistoryDeletesBinariesKeepsTheFlag() {
        val (nb, root) = device()
        val r = FoxLegacyMigration.migrate(root)
        assertEquals("legacy/dynamic-state.json", r.stateMovedTo)
        assertEquals("history kept byte for byte", stateJson, File(root, "legacy/dynamic-state.json").readText())
        assertFalse(File(root, "state.json").exists())
        assertFalse(File(root, "cores").exists())
        assertFalse(File(root, "staging").exists())
        assertFalse(File(root, "state.json.tmp").exists())
        assertEquals(1, r.coreDirsDeleted); assertEquals(1, r.stagingFilesDeleted)
        assertEquals(4096L + 10 + "partial".length, r.bytesFreed)
        assertEquals("runtime switch untouched", "1", File(nb, "fox_enabled.flag").readText())
        assertFalse(FoxLegacyMigration.needed(root))
    }

    @Test fun idempotent() {
        val (_, root) = device()
        FoxLegacyMigration.migrate(root)
        val again = FoxLegacyMigration.migrate(root)
        assertFalse(again.changed)
        assertNull(again.stateMovedTo)
        assertEquals(stateJson, File(root, "legacy/dynamic-state.json").readText())
    }

    @Test fun freshInstallIsANoOp() {
        val root = File(tmp.root, "no_backup/fox")
        val r = FoxLegacyMigration.migrate(root)
        assertFalse(r.changed)
        assertFalse("nothing created", root.exists())
    }

    @Test fun crashAfterTheMoveIsFinishedByTheNextRun() {
        val (_, root) = device()
        // simulate: state moved, process died before the binaries were deleted
        File(root, "legacy").mkdirs()
        File(root, "state.json").renameTo(File(root, "legacy/dynamic-state.json"))
        assertTrue(FoxLegacyMigration.needed(root))
        val r = FoxLegacyMigration.migrate(root)
        assertNull(r.stateMovedTo)
        assertFalse(File(root, "cores").exists())
        assertEquals(stateJson, File(root, "legacy/dynamic-state.json").readText())
    }

    @Test fun aSecondHistoryIsNeverOverwritten() {
        val (_, root) = device()
        FoxLegacyMigration.migrate(root)
        // an older (dynamic) build ran again after a downgrade and wrote a new state
        File(root, "state.json").writeText("""{"max_serial":3}""")
        val r = FoxLegacyMigration.migrate(root)
        assertEquals("legacy/dynamic-state.2.json", r.stateMovedTo)
        assertEquals(stateJson, File(root, "legacy/dynamic-state.json").readText())
        assertEquals("""{"max_serial":3}""", File(root, "legacy/dynamic-state.2.json").readText())
    }

    @Test fun symlinksAreNeverFollowed() {
        val (_, root) = device()
        val outside = tmp.newFolder("outside")
        val victim = File(outside, "precious.txt").apply { writeText("keep me") }
        Files.createSymbolicLink(File(root, "cores/link-out").toPath().also { File(root, "cores").setWritable(true, true) }, outside.toPath())
        FoxLegacyMigration.migrate(root)
        assertTrue("target of a link inside cores/ survives", victim.isFile)
        assertEquals("keep me", victim.readText())
    }
}
