package com.chakcaad.aethone.fox

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.chakcaad.aethone.fox.FoxHarnessInstrumentedTest.Companion.ctx
import com.chakcaad.aethone.fox.FoxHarnessInstrumentedTest.Companion.foxPid
import com.chakcaad.aethone.fox.FoxHarnessInstrumentedTest.Companion.harnessOrSkip
import com.chakcaad.aethone.fox.FoxHarnessInstrumentedTest.Companion.listening1824
import com.chakcaad.aethone.fox.FoxHarnessInstrumentedTest.Companion.map
import com.chakcaad.aethone.fox.FoxHarnessInstrumentedTest.Companion.owner
import com.chakcaad.aethone.fox.FoxHarnessInstrumentedTest.Companion.vaultFp
import com.chakcaad.aethone.fox.FoxHarnessInstrumentedTest.Companion.vaultReady
import com.chakcaad.aethone.fox.channel.FoxChannel
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.FixMethodOrder
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.MethodSorters
import java.io.File

/// M4.5 — app/process restart (part B of FoxHarnessInstrumentedTest#h09).
/// The previous instrumentation left a RUNNING Fox session; its end killed
/// every process of the app (main + :fox). A new process must NOT adopt any
/// live tunnel: no listener on 1824, no TUN credentials, no guard; the vault
/// holds exactly the committed credential h09 recorded; a fresh START works.
@RunWith(AndroidJUnit4::class)
@FixMethodOrder(MethodSorters.NAME_ASCENDING)
class FoxHarnessRestartProbe {
    @Test fun r01_newProcess_noAdoption_vaultConsistent_freshStartWorks() {
        harnessOrSkip()
        FoxEngineWiringInstrumentedTest.barrierOrSkip()
        val prev = JSONObject(File(ctx.filesDir, FoxHarnessInstrumentedTest.RESULTS).readText())
        assertNotEquals("a new main process", prev.getInt("h09_main_pid"), android.os.Process.myPid())
        val m = FoxEngineWiringInstrumentedTest.RecordingMessenger()
        FoxChannel.register(ctx, m)
        // nothing was adopted or restored at launch
        assertEquals(false, map(m.call("status"))["running"])
        assertNull(FoxEngineOwner.tunnelCredentials(1824))
        assertTrue(FoxPortGuard.snapshot().armedPorts.isEmpty())
        assertFalse("no orphan listener on 1824", listening1824())
        val oldFox = prev.optInt("h09_fox_pid", -1)
        assertTrue("the old :fox died with the app", foxPid() == null || foxPid() != oldFox)
        // the vault is exactly what the last commit left
        assertEquals(prev.getLong("h09_vault_generation"), vaultReady().generation)
        assertEquals(prev.getString("h09_vault_fp"), vaultFp())
        // a fresh START from the vault works in the new process
        assertTrue(FoxFeature.setEnabled(ctx, true))
        owner.resetForTest()
        assertTrue(owner.setTestUpstream(FoxHarnessInstrumentedTest.testUpstream()))
        val r = map(m.call("start", null, 150))
        assertEquals("$r", true, r["ok"])
        assertEquals(true, map(m.call("stop"))["ok"])
        assertFalse(listening1824())
        // clean up: sign out (STOP -> ACK drop -> wipe), Fox off
        owner.vaultForTest().wipe()
        owner.resetForTest()
        FoxFeature.setEnabled(ctx, false)
    }
}
