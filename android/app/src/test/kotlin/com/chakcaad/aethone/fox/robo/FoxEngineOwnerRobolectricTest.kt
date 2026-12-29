package com.chakcaad.aethone.fox.robo

import android.content.Context
import com.chakcaad.aethone.fox.FoxEngineOwner
import com.chakcaad.aethone.fox.FoxFeature
import com.chakcaad.aethone.fox.FoxPortGuard
import com.chakcaad.aethone.fox.FoxTunGate
import com.chakcaad.aethone.shield.SocksAuth
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/// M4.4 — the Android owner + the VPN glue on a real (Robolectric) Context:
/// with Fox's flag at its default (OFF) the `aethone/fox` surface refuses
/// before anything exists, and the exact credential expression
/// AethoneVpnService.startTunnel evaluates gives a 1824 tunnel NO
/// credentials (fail closed) while every other tunnel keeps the Shield's.
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class FoxEngineOwnerRobolectricTest {
    private val ctx: Context get() = RuntimeEnvironment.getApplication()

    @After fun tearDown() {
        runCatching { FoxFeature.setEnabled(ctx, false) }
        runCatching { FoxEngineOwner.get(ctx).resetForTest() }
    }

    /// AethoneVpnService.startTunnel's credential choice, verbatim.
    private fun tunCreds(port: Int, endpoints: List<String>, shield: SocksAuth.Credentials?): SocksAuth.Credentials? {
        val foxTunnel = FoxTunGate.usesFoxCredentials(port, endpoints)
        return FoxTunGate.socksCredentials(foxTunnel, FoxEngineOwner.tunnelCredentials(port), shield)
    }

    @Test fun r1_defaultFlagOff_refusesBeforeAnything() {
        assertFalse("Fox flag defaults to OFF", FoxFeature.enabled(ctx))
        val owner = FoxEngineOwner.get(ctx)
        val g = owner.gate()
        assertEquals(false, g["visible"])
        assertEquals("not_checked", g["vault"])
        val r = owner.start()
        assertEquals(false, r["ok"])
        assertEquals("E_DISABLED", r["code"])
        assertEquals("disabled", r["kind"])
        assertEquals(false, owner.status()["running"])
        assertEquals(false, owner.probe(1000)["ok"])
        assertEquals(true, owner.stop()["ok"])
        assertTrue(FoxPortGuard.snapshot().armedPorts.isEmpty())
        assertNull(FoxEngineOwner.tunnelCredentials(1824))
        assertNull(FoxEngineOwner.tunnelKey(1824))
    }

    @Test fun r2_vpnGlue_foxTunnelWithoutSession_hasNoCredentials_othersUnchanged() {
        val shield = SocksAuth.Credentials("aeShield01", "Secret0123456789")
        assertNull("a 1824 tunnel never presents the Shield secret", tunCreds(1824, emptyList(), shield))
        assertNull(tunCreds(1824, emptyList(), null))
        for (p in listOf(1819, 1820, 1821, 1822)) assertEquals("$p", shield, tunCreds(p, emptyList(), shield))
        // a hybrid is never a Fox-credential tunnel (Fox is not part of hybrids)
        assertEquals(shield, tunCreds(1819, listOf("127.0.0.1:1819", "127.0.0.1:1824"), shield))
        assertEquals("off", FoxTunGate.udpMode(1824, emptyList()))
    }

    @Test fun r3_flagOnAttempt_releaseRuleOrVaultGate_neverStartsWithoutACommittedCredential() {
        val enabled = FoxFeature.setEnabled(ctx, true)
        // a non-debuggable build refuses the flag (FoxBundledCore.RELEASE_READY=false)
        assertEquals(FoxFeature.debuggable(ctx), enabled)
        val owner = FoxEngineOwner.get(ctx)
        val r = owner.start()
        assertEquals(false, r["ok"])
        // flag refused → E_DISABLED; flag on → the vault gate (no AndroidKeyStore
        // under Robolectric → E_VAULT; empty vault → E_NOT_SIGNED_IN). Never ok.
        assertTrue("${r["code"]}", r["code"] in setOf("E_DISABLED", "E_VAULT", "E_NOT_SIGNED_IN"))
        assertTrue(FoxPortGuard.snapshot().armedPorts.isEmpty())
        assertNull(FoxEngineOwner.tunnelCredentials(1824))
    }
}
