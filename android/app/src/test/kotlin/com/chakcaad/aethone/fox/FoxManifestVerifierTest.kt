package com.chakcaad.aethone.fox

import com.chakcaad.aethone.fox.FoxTestKeys.NOW
import com.chakcaad.aethone.fox.FoxVerifyException.Reason
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class FoxManifestVerifierTest {
    private val k1 = FoxTestKeys.newKey()
    private val k2 = FoxTestKeys.newKey()
    private val stranger = FoxTestKeys.newKey()
    private val device = FoxDeviceContext(listOf("arm64-v8a", "armeabi-v7a"), 29, 8)
    private val trust = FoxTrustState(5, emptySet())

    private fun verifier(revoked: Set<String> = emptySet(), now: Long = NOW) =
        FoxManifestVerifier(listOf(k1.pinned, k2.pinned), revoked, setOf(1)) { now }

    private fun expect(reason: Reason, block: () -> Unit) {
        try {
            block()
            fail("expected $reason")
        } catch (e: FoxVerifyException) {
            assertEquals(e.message, reason, e.reason)
        }
    }

    @Test fun goodSignature() {
        val raw = FoxTestKeys.manifest(k1.id)
        val v = verifier().verify(raw, k1.sign(raw), trust, device)
        assertEquals(5L, v.manifest.serial)
        assertEquals("arm64-v8a", v.artifact.abi)
    }

    @Test fun standbyKeyAlsoAccepted() {
        val raw = FoxTestKeys.manifest(k2.id)
        assertEquals(k2.id, verifier().verify(raw, k2.sign(raw), trust, device).manifest.keyId)
    }

    @Test fun badSignature() {
        val raw = FoxTestKeys.manifest(k1.id)
        // Signed by a different private key but claiming k1's id.
        expect(Reason.BAD_SIGNATURE) { verifier().verify(raw, stranger.sign(raw, k1.id), trust, device) }
    }

    @Test fun malformedDerSignature() {
        val raw = FoxTestKeys.manifest(k1.id)
        val env = """{"alg":"ECDSA_P256_SHA256","key_id":"${k1.id}","sig":"AAAA"}""".toByteArray()
        expect(Reason.BAD_SIGNATURE) { verifier().verify(raw, env, trust, device) }
    }

    @Test fun wrongKeyId() {
        val raw = FoxTestKeys.manifest(stranger.id)
        expect(Reason.UNKNOWN_KEY) { verifier().verify(raw, stranger.sign(raw), trust, device) }
    }

    @Test fun revokedKeyCompiledIn() {
        val raw = FoxTestKeys.manifest(k1.id)
        expect(Reason.REVOKED_KEY) { verifier(revoked = setOf(k1.id)).verify(raw, k1.sign(raw), trust, device) }
    }

    @Test fun revokedKeyLearnedFromEarlierManifest() {
        val raw = FoxTestKeys.manifest(k1.id)
        expect(Reason.REVOKED_KEY) { verifier().verify(raw, k1.sign(raw), FoxTrustState(5, setOf(k1.id)), device) }
    }

    @Test fun manifestCannotRevokeItsOwnKey() {
        val raw = FoxTestKeys.manifest(k1.id, revokedKeys = listOf(k1.id))
        expect(Reason.SELF_REVOKED) { verifier().verify(raw, k1.sign(raw), trust, device) }
    }

    @Test fun manifestRevokingOtherKeyIsAccepted() {
        val raw = FoxTestKeys.manifest(k2.id, revokedKeys = listOf(k1.id))
        val v = verifier().verify(raw, k2.sign(raw), trust, device)
        assertEquals(listOf(k1.id), v.manifest.revokedKeyIds)
    }

    @Test fun expired() {
        val raw = FoxTestKeys.manifest(k1.id, expiresAt = NOW)
        expect(Reason.EXPIRED) { verifier().verify(raw, k1.sign(raw), trust, device) }
    }

    @Test fun downgrade() {
        val raw = FoxTestKeys.manifest(k1.id, serial = 4)
        expect(Reason.DOWNGRADE) { verifier().verify(raw, k1.sign(raw), trust, device) }
    }

    @Test fun sameSerialReinstallAllowed() {
        val raw = FoxTestKeys.manifest(k1.id, serial = 5)
        assertEquals(5L, verifier().verify(raw, k1.sign(raw), FoxTrustState(5, emptySet()), device).manifest.serial)
    }

    @Test fun revokedSerial() {
        val raw = FoxTestKeys.manifest(k1.id, serial = 6, revokedSerials = listOf(6))
        expect(Reason.REVOKED_SERIAL) { verifier().verify(raw, k1.sign(raw), trust, device) }
    }

    @Test fun abiMismatch() {
        val raw = FoxTestKeys.manifest(k1.id)
        expect(Reason.ABI_MISMATCH) {
            verifier().verify(raw, k1.sign(raw), trust, FoxDeviceContext(listOf("armeabi-v7a"), 29, 8))
        }
    }

    @Test fun abiPreferenceOrder() {
        val raw = FoxTestKeys.manifest(k1.id)
        val v = verifier().verify(raw, k1.sign(raw), trust, FoxDeviceContext(listOf("x86_64", "arm64-v8a"), 30, 8))
        assertEquals("x86_64", v.artifact.abi)
    }

    @Test fun minApi() {
        val raw = FoxTestKeys.manifest(k1.id)
        expect(Reason.ANDROID_TOO_OLD) {
            verifier().verify(raw, k1.sign(raw), trust, FoxDeviceContext(listOf("x86_64"), 28, 8))
        }
    }

    @Test fun minAppVersion() {
        val raw = FoxTestKeys.manifest(k1.id)
        expect(Reason.APP_TOO_OLD) {
            verifier().verify(raw, k1.sign(raw), trust, FoxDeviceContext(listOf("arm64-v8a"), 29, 7))
        }
    }

    @Test fun coreApiUnsupported() {
        val raw = FoxTestKeys.manifest(k1.id, coreApi = 2)
        expect(Reason.CORE_API) { verifier().verify(raw, k1.sign(raw), trust, device) }
    }

    @Test fun tamperedBytes() {
        val raw = FoxTestKeys.manifest(k1.id)
        val sig = k1.sign(raw)
        val tampered = String(raw).replace("\"serial\":5", "\"serial\":9").toByteArray()
        expect(Reason.BAD_SIGNATURE) { verifier().verify(tampered, sig, trust, device) }
        val flipped = raw.copyOf().also { it[it.size / 2] = (it[it.size / 2].toInt() xor 1).toByte() }
        expect(Reason.BAD_SIGNATURE) { verifier().verify(flipped, sig, trust, device) }
    }

    @Test fun reserialisedWhitespaceRejected() {
        val raw = FoxTestKeys.manifest(k1.id)
        val sig = k1.sign(raw)
        val pretty = String(raw).replace(",\"", ", \"").toByteArray()
        expect(Reason.BAD_SIGNATURE) { verifier().verify(pretty, sig, trust, device) }
    }

    @Test fun envelopeKeyIdMustMatchManifest() {
        val raw = FoxTestKeys.manifest(k2.id)
        expect(Reason.KEY_ID_MISMATCH) { verifier().verify(raw, k1.sign(raw), trust, device) }
    }

    @Test fun httpArtifactRejectedEvenIfSigned() {
        val raw = FoxTestKeys.manifest(k1.id, artifacts = listOf(FoxTestKeys.artifact("arm64-v8a", url = "http://github.com/a.so")))
        expect(Reason.SCHEMA) { verifier().verify(raw, k1.sign(raw), trust, device) }
    }

    @Test fun unsupportedAlg() {
        val raw = FoxTestKeys.manifest(k1.id)
        val env = String(k1.sign(raw)).replace("ECDSA_P256_SHA256", "ED25519").toByteArray()
        expect(Reason.ALG) { verifier().verify(raw, env, trust, device) }
    }

    @Test fun oversizeManifest() {
        val raw = ByteArray(FoxManifestVerifier.MAX_MANIFEST_BYTES + 1) { ' '.code.toByte() }
        expect(Reason.SIZE) { verifier().verify(raw, k1.sign(raw), trust, device) }
    }

    @Test fun pinnedKeyIdMustMatchSpki() {
        try {
            FoxManifestVerifier(listOf(FoxPinnedKey("fox-0000000000000000", k1.spkiB64)), emptySet(), setOf(1))
            fail("mismatched pinned key id accepted")
        } catch (e: IllegalArgumentException) {
            assertTrue(e.message!!.contains("does not match"))
        }
    }

    @Test fun releasePinsAreEmptySoReleaseCannotInstall() {
        assertTrue(FoxPinnedKeys.RELEASE.isEmpty())
        val raw = FoxTestKeys.manifest(k1.id)
        expect(Reason.UNKNOWN_KEY) {
            FoxManifestVerifier(FoxPinnedKeys.RELEASE, FoxPinnedKeys.REVOKED, FoxPinnedKeys.SUPPORTED_CORE_API) { NOW }
                .verify(raw, k1.sign(raw), trust, device)
        }
    }

    /// Interop: the manifest + signature produced by the Go tool
    /// (AETHONE-fox-core tools/foxsign, PoC serial 1) verify byte-for-byte here
    /// with the TEST public key that FoxDebugKeys pins.
    @Test fun goFoxsignVectorVerifies() {
        val raw = javaClass.getResourceAsStream("/fox/fox-manifest.json")!!.readBytes()
        val sig = javaClass.getResourceAsStream("/fox/fox-manifest.json.sig")!!.readBytes()
        val testKeys = listOf(
            FoxPinnedKey("fox-71e4a0bd89bc0142", "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEiEdTilONEamj8TxJ4OBRTXK0XOIVY4rVGNrvnALTH7f0dhQTa4eAKraZ5mre7odbuff6dZy28rCWBF5xpyr5sw=="),
            FoxPinnedKey("fox-a6a177b18def9d12", "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE5qj8mvV6i4QicN1OEftEodCRW5KH3122X0mS1go8I12rpT1FKd4AZo6RX0oSuTxbL7baQiMMNVQD+IeVj2qFJQ=="),
        )
        val v = FoxManifestVerifier(testKeys, emptySet(), setOf(1)) { 1_797_421_300L }
            .verify(raw, sig, FoxTrustState(0, emptySet()), FoxDeviceContext(listOf("arm64-v8a"), 29, 8))
        assertEquals(1L, v.manifest.serial)
        assertEquals("6db200e5ffcdaad56c64508af4398e9bd95a670cf4bf60eeff7097add93b5f3c", v.artifact.sha256)
        assertEquals(3456496L, v.artifact.size)
        // one flipped byte → rejected
        val bad = raw.copyOf().also { it[10] = (it[10].toInt() xor 1).toByte() }
        try {
            FoxManifestVerifier(testKeys, emptySet(), setOf(1)) { 1_797_421_300L }
                .verify(bad, sig, FoxTrustState(0, emptySet()), FoxDeviceContext(listOf("arm64-v8a"), 29, 8))
            fail("tampered Go vector accepted")
        } catch (e: FoxVerifyException) {
            assertEquals(Reason.BAD_SIGNATURE, e.reason)
        }
    }

    @Test fun base64DecoderMatchesJdk() {
        val r = java.util.Random(1)
        for (n in 0..70) {
            val b = ByteArray(n).also { r.nextBytes(it) }
            val s = java.util.Base64.getEncoder().encodeToString(b)
            assertTrue(b.contentEquals(FoxBytes.base64Decode(s)))
        }
        for (bad in listOf("A", "AB=C", "A===", "AB*D")) {
            try {
                FoxBytes.base64Decode(bad)
                fail("accepted $bad")
            } catch (_: IllegalArgumentException) {
            }
        }
    }

    // ---- Phase 1.1: owner revocation of artifacts (optional signed field)

    @Test fun revokedArtifactsOptionalAndParsed() {
        val absent = FoxTestKeys.manifest(k1.id)
        assertTrue(verifier().verify(absent, k1.sign(absent), trust, device).manifest.revokedArtifacts.isEmpty())
        val sha = "b".repeat(64)
        val raw = FoxTestKeys.manifest(k1.id, revokedArtifacts = listOf(sha))
        assertEquals(listOf(sha), verifier().verify(raw, k1.sign(raw), trust, device).manifest.revokedArtifacts)
    }

    @Test fun revokedArtifactsMustBeHexAndNotSelf() {
        val bad = FoxTestKeys.manifest(k1.id, revokedArtifacts = listOf("not-a-hash"))
        expect(Reason.SCHEMA) { verifier().verify(bad, k1.sign(bad), trust, device) }
        val self = FoxTestKeys.manifest(k1.id, revokedArtifacts = listOf(FoxTestKeys.H0))
        expect(Reason.SCHEMA) { verifier().verify(self, k1.sign(self), trust, device) }
    }

    @Test fun revocationListIsCoveredBySignature() {
        val raw = FoxTestKeys.manifest(k1.id, revokedArtifacts = listOf("b".repeat(64)))
        val sig = k1.sign(raw)
        val stripped = FoxTestKeys.manifest(k1.id)
        expect(Reason.BAD_SIGNATURE) { verifier().verify(stripped, sig, trust, device) }
    }
}
