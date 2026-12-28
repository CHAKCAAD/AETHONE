package com.chakcaad.aethone.fox

import com.chakcaad.aethone.fox.vault.AndroidVaultIo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/// M4.3 C3 — Android hardening audit of the Fox surface, as executable checks
/// (static source/manifest/resource rules + the pure IPC gate). Each test
/// names the finding it pins (docs/FOX-HARDENING.md).
class FoxHardeningAuditTest {
    /// android/app/src, found from the Gradle module dir or the repo root.
    private val src: File by lazy {
        var d: File? = File("").absoluteFile
        while (d != null) {
            for (c in listOf(File(d, "src/main/kotlin"), File(d, "android/app/src/main/kotlin"))) if (c.isDirectory) return@lazy c.parentFile.parentFile
            d = d.parentFile
        }
        error("android/app/src not found from ${File("").absolutePath}")
    }
    private fun read(rel: String) = File(src, rel).readText()
    private val foxMain get() = File(src, "main/kotlin/com/chakcaad/aethone/fox")
    private val foxDebug get() = File(src, "debug/kotlin/com/chakcaad/aethone/fox")

    /// H1 — no log line in fox/** prints a config, request, reply JSON or a
    /// credential unless it goes through FoxRedact.
    @Test fun h1_noSecretBearingValueIsLogged() {
        val risky = Regex("""\$\{?(config|json|request|requestJson|configJson|token|password|refreshToken|secret|data|r\.json|r\.error|t\.message|e\.message)\b""")
        val offenders = (foxMain.walkTopDown() + foxDebug.walkTopDown()).filter { it.isFile && it.name.endsWith(".kt") }.flatMap { f ->
            f.readLines().mapIndexedNotNull { i, line ->
                val code = line.substringBefore("///").trim()
                val isLog = Regex("""\b(Log\.[vdiwe]|Log\.wtf|println|Timber\.)\s*\(""").containsMatchIn(code)
                if (isLog && risky.containsMatchIn(code) && !code.contains("FoxRedact")) "${f.name}:${i + 1}: $code" else null
            }
        }.toList()
        assertTrue("unredacted log lines:\n" + offenders.joinToString("\n"), offenders.isEmpty())
    }

    /// H2 — the debug PoC driver's own failure line is redacted too.
    @Test fun h2_pocReceiverRedactsThrowableMessages() {
        val t = read("debug/kotlin/com/chakcaad/aethone/fox/FoxPocReceiver.kt")
        assertFalse(t.contains("\"error\" to \"\${t.javaClass.simpleName}: \${t.message}\""))
        assertTrue(t.contains("FoxRedact.json(t.message)"))
    }

    /// H3 — crash breadcrumb: scrubbed before it reaches disk.
    @Test fun h3_crashBreadcrumbIsScrubbed() {
        val t = read("main/kotlin/com/chakcaad/aethone/MainActivity.kt")
        assertTrue(t.contains("FoxRedact.json(Log.getStackTraceString(throwable))"))
        val trace = "java.lang.IllegalStateException: bad reply {\"ok\":true,\"refresh_token\":\"RT-SYNTH-0001-abcdef0123456789\",\"socks_password\":\"pw0123456789abcdef\"}\n\tat x.y(Z.kt:1)"
        val out = FoxRedact.json(trace)!!
        assertFalse(out.contains("RT-SYNTH-0001"))
        assertFalse(out.contains("pw0123456789abcdef"))
        assertTrue(out.contains("at x.y(Z.kt:1)"))
    }

    /// H4 — backup / device-transfer exclusions: the Fox no_backup tree and
    /// the crash breadcrumb, in Auto Backup (≤ 11) and both Android 12+ sections.
    @Test fun h4_backupAndTransferExclusions() {
        val legacy = read("main/res/xml/backup_rules.xml")
        assertTrue(legacy.contains("""<exclude domain="root" path="no_backup/fox" />"""))
        assertTrue(legacy.contains("""<exclude domain="file" path="aethone-crash.txt" />"""))
        val x = read("main/res/xml/data_extraction_rules.xml")
        for (section in listOf("cloud-backup", "device-transfer")) {
            val body = x.substringAfter("<$section>").substringBefore("</$section>")
            assertTrue("$section: fox", body.contains("""<exclude domain="root" path="no_backup/fox" />"""))
            assertTrue("$section: crash", body.contains("""<exclude domain="file" path="aethone-crash.txt" />"""))
        }
        val m = read("main/AndroidManifest.xml")
        assertTrue(m.contains("android:fullBackupContent=\"@xml/backup_rules\""))
        assertTrue(m.contains("android:dataExtractionRules=\"@xml/data_extraction_rules\""))
        assertEquals("fox/vault", AndroidVaultIo.RELATIVE_DIR) // lives under noBackupFilesDir
    }

    /// H5 — the :fox service is private: not exported, own process, no
    /// intent-filter; the debug drivers are DUMP-gated.
    @Test fun h5_foxServiceNotExported() {
        val m = read("main/AndroidManifest.xml")
        val svc = Regex("""<service\s+[^>]*android:name="\.fox\.FoxCoreService"[^>]*/>""").find(m)?.value
        assertNotNull("FoxCoreService must be a self-closing element without intent-filter", svc)
        assertTrue(svc!!.contains("android:exported=\"false\""))
        assertTrue(svc.contains("android:process=\":fox\""))
        val dbg = read("debug/AndroidManifest.xml")
        val rec = Regex("""<receiver\s+[^>]*android:name="com\.chakcaad\.aethone\.fox\.FoxPocReceiver"[^>]*>""").find(dbg)!!.value
        assertTrue(rec.contains("android:permission=\"android.permission.DUMP\""))
        // every exported service in the main manifest is permission-protected
        Regex("""<service\b[^>]*>""").findAll(m).map { it.value }.filter { it.contains("android:exported=\"true\"") }.forEach {
            assertTrue("exported service without permission: $it", it.contains("android:permission="))
        }
    }

    /// H6 — IPC caller check: only this app's uid; unknown codes and stray
    /// Bundle keys refused; refusal texts name fields, never values.
    @Test fun h6_ipcCallerUidAndBundleGate() {
        val cfg = FoxSession.create(1824).configJson()
        assertEquals("caller uid refused", FoxIpc.validate(FoxIpc.MSG_START, 10_001, 10_002, true, setOf(FoxIpc.KEY_CONFIG), cfg))
        assertEquals("caller uid refused", FoxIpc.validate(FoxIpc.MSG_STATUS, -1, 10_002, true, emptySet(), null))
        assertEquals("unexpected request data", FoxIpc.validate(FoxIpc.MSG_STATUS, 10_002, 10_002, true, setOf("x"), null))
        assertNull(FoxIpc.validate(FoxIpc.MSG_START, 10_002, 10_002, true, setOf(FoxIpc.KEY_CONFIG), cfg))
        val s = FoxSession.create(1824)
        val bad = s.configJson().replace("\"listen_host\":\"127.0.0.1\"", "\"listen_host\":\"0.0.0.0\"")
        val why = FoxIpc.validate(FoxIpc.MSG_START, 10_002, 10_002, true, setOf(FoxIpc.KEY_CONFIG), bad)!!
        assertFalse(why.contains(s.password)); assertFalse(why.contains(s.username))
        // the service answers a foreign caller with nothing at all
        val svc = read("main/kotlin/com/chakcaad/aethone/fox/FoxCoreService.kt")
        assertTrue(svc.contains("if (replyTo != null && msg.sendingUid == Process.myUid())"))
    }

    /// H7 — vault files: owner-only modes enforced on open.
    @Test fun h7_vaultModesOwnerOnly() {
        assertEquals(0b111_000_000, AndroidVaultIo.MODE_DIR)
        assertEquals(0b110_000_000, AndroidVaultIo.MODE_FILE)
        val io = read("main/kotlin/com/chakcaad/aethone/fox/vault/AndroidVaultIo.kt")
        assertTrue(io.contains("restrict(dir)"))
        // no world-readable / external storage APIs in the Fox tree
        val bad = listOf("MODE_WORLD_READABLE", "MODE_WORLD_WRITEABLE", "getExternalFilesDir", "Environment.getExternalStorage", "setReadable(true, false)")
        val hits = foxMain.walkTopDown().filter { it.isFile && it.name.endsWith(".kt") }.flatMap { f -> bad.filter { f.readText().contains(it) }.map { "${f.name}: $it" } }.toList()
        assertTrue(hits.toString(), hits.isEmpty())
    }

    /// H8 — no temp files in the Fox tree outside the vault's own *.tmp
    /// protocol (deleted on open) and the health record's atomic write.
    @Test fun h8_noStrayTempFiles() {
        val hits = foxMain.walkTopDown().filter { it.isFile && it.name.endsWith(".kt") }
            .filter { f -> listOf("createTempFile", "deleteOnExit", "cacheDir").any { f.readText().contains(it) } }.map { it.name }.toList()
        assertTrue(hits.toString(), hits.isEmpty())
    }

    /// H9 — R8: the JNI keep rule is the narrow one (no package wildcard).
    @Test fun h9_proguardKeepIsNarrow() {
        val pro = File(src.parentFile, "proguard-rules.pro").readText()
        assertTrue(pro.contains("-keep,includedescriptorclasses class com.chakcaad.aethone.fox.FoxNative {\n    native <methods>;\n}"))
        assertFalse(Regex("""-keep[a-z,]*\s+class\s+\*\*""").containsMatchIn(pro))
        assertFalse(pro.contains("com.chakcaad.aethone.fox.**"))
    }
}
