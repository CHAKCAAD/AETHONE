package com.chakcaad.aethone.fox

import java.math.BigInteger
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.X509EncodedKeySpec

/// One pinned manifest-signing public key (ECDSA P-256, SPKI DER base64).
/// [keyId] must equal "fox-" + first 16 hex of SHA-256(SPKI DER); the
/// verifier refuses to start if it does not (catches copy/paste mistakes).
data class FoxPinnedKey(val keyId: String, val spkiBase64: String)

/// What this device is: ABIs in preference order (Build.SUPPORTED_ABIS),
/// API level, and AETHONE's build number (versionCode % 1000).
data class FoxDeviceContext(val supportedAbis: List<String>, val sdkInt: Int, val appBuild: Int)

/// Persisted trust state (owned by [FoxCoreStore]): the highest serial ever
/// accepted (anti-downgrade floor) and key ids revoked by earlier signed
/// manifests (revocations are only ever added).
data class FoxTrustState(val minAcceptedSerial: Long, val revokedKeyIds: Set<String>)

class FoxVerifyException(val reason: Reason, message: String) : Exception(message) {
    enum class Reason {
        SIZE, ENVELOPE, ALG, UNKNOWN_KEY, REVOKED_KEY, BAD_SIGNATURE, SCHEMA, KEY_ID_MISMATCH,
        SELF_REVOKED, EXPIRED, DOWNGRADE, REVOKED_SERIAL, CORE_API, ABI_MISMATCH, ANDROID_TOO_OLD, APP_TOO_OLD,
    }
}

data class FoxVerified(val manifest: FoxManifest, val artifact: FoxArtifact)

/// ECDSA-P256 (SHA256withECDSA, ASN.1 DER signature) verifier for the Fox
/// core manifest.
///
/// Order (cheap and authenticated checks first; nothing from the manifest is
/// trusted before the signature verifies):
///   size cap → envelope → alg → key id pinned → key not revoked (compiled-in
///   ∪ learned) → signature over the EXACT raw bytes → parse + schema →
///   manifest key_id == envelope key_id → manifest does not revoke its own key
///   → not expired → serial ≥ floor (anti-downgrade) → serial not revoked →
///   core_api supported → artifact for the first matching device ABI →
///   min_api → min_app_version.
///
/// Platform JCA on API 24+ provides "SHA256withECDSA" and EC KeyFactory, so
/// no extra dependency is needed.
class FoxManifestVerifier(
    pinned: List<FoxPinnedKey>,
    private val compiledRevokedKeyIds: Set<String>,
    private val supportedCoreApi: Set<Int>,
    private val nowEpochSeconds: () -> Long = { System.currentTimeMillis() / 1000 },
) {
    companion object {
        const val MAX_MANIFEST_BYTES = 64 * 1024
        const val ALG = "ECDSA_P256_SHA256"
        private val P256_ORDER = BigInteger("FFFFFFFF00000000FFFFFFFFFFFFFFFFBCE6FAADA7179E84F3B9CAC2FC632551", 16)

        fun keyIdOf(spkiDer: ByteArray): String {
            val h = MessageDigest.getInstance("SHA-256").digest(spkiDer)
            return "fox-" + FoxBytes.hex(h.copyOf(8))
        }
    }

    private val keys: Map<String, ECPublicKey>

    init {
        val kf = KeyFactory.getInstance("EC")
        keys = pinned.associate { p ->
            val der = FoxBytes.base64Decode(p.spkiBase64)
            val k = kf.generatePublic(X509EncodedKeySpec(der)) as? ECPublicKey
                ?: throw IllegalArgumentException("pinned key ${p.keyId} is not EC")
            require(k.params.order == P256_ORDER) { "pinned key ${p.keyId} is not P-256" }
            require(keyIdOf(der) == p.keyId) { "pinned key id ${p.keyId} does not match its SPKI (${keyIdOf(der)})" }
            p.keyId to k
        }
    }

    private fun fail(r: FoxVerifyException.Reason, m: String): Nothing = throw FoxVerifyException(r, m)

    fun verify(raw: ByteArray, envelopeBytes: ByteArray, trust: FoxTrustState, device: FoxDeviceContext): FoxVerified {
        if (raw.isEmpty() || raw.size > MAX_MANIFEST_BYTES) fail(FoxVerifyException.Reason.SIZE, "manifest size ${raw.size}")
        val env = try {
            FoxManifestParser.envelope(envelopeBytes)
        } catch (e: IllegalArgumentException) {
            fail(FoxVerifyException.Reason.ENVELOPE, "envelope: ${e.message}")
        }
        if (env.alg != ALG) fail(FoxVerifyException.Reason.ALG, "alg ${env.alg}")
        val key = keys[env.keyId] ?: fail(FoxVerifyException.Reason.UNKNOWN_KEY, "key ${env.keyId} not pinned")
        if (env.keyId in compiledRevokedKeyIds || env.keyId in trust.revokedKeyIds) {
            fail(FoxVerifyException.Reason.REVOKED_KEY, "key ${env.keyId} revoked")
        }
        val ok = try {
            Signature.getInstance("SHA256withECDSA").run {
                initVerify(key)
                update(raw)
                verify(env.sigDer)
            }
        } catch (e: java.security.SignatureException) {
            false // malformed DER
        }
        if (!ok) fail(FoxVerifyException.Reason.BAD_SIGNATURE, "signature does not verify")

        // ---- authenticated from here on ----
        val m = try {
            FoxManifestParser.manifest(raw)
        } catch (e: IllegalArgumentException) {
            fail(FoxVerifyException.Reason.SCHEMA, "manifest: ${e.message}")
        }
        if (m.keyId != env.keyId) fail(FoxVerifyException.Reason.KEY_ID_MISMATCH, "manifest key_id ${m.keyId} != ${env.keyId}")
        if (env.keyId in m.revokedKeyIds) fail(FoxVerifyException.Reason.SELF_REVOKED, "manifest revokes its own key")
        if (nowEpochSeconds() >= m.expiresAt) fail(FoxVerifyException.Reason.EXPIRED, "expired at ${m.expiresAt}")
        if (m.serial < trust.minAcceptedSerial) fail(FoxVerifyException.Reason.DOWNGRADE, "serial ${m.serial} < ${trust.minAcceptedSerial}")
        if (m.serial in m.revokedSerials) fail(FoxVerifyException.Reason.REVOKED_SERIAL, "serial ${m.serial} revoked")
        if (m.coreApi !in supportedCoreApi) fail(FoxVerifyException.Reason.CORE_API, "core_api ${m.coreApi}")
        for (abi in device.supportedAbis) {
            val a = m.artifacts.firstOrNull { it.abi == abi } ?: continue
            if (device.sdkInt < a.minApi) fail(FoxVerifyException.Reason.ANDROID_TOO_OLD, "API ${device.sdkInt} < ${a.minApi}")
            if (device.appBuild < a.minAppVersion) fail(FoxVerifyException.Reason.APP_TOO_OLD, "app ${device.appBuild} < ${a.minAppVersion}")
            return FoxVerified(m, a)
        }
        fail(FoxVerifyException.Reason.ABI_MISMATCH, "no artifact for ${device.supportedAbis}")
    }
}
