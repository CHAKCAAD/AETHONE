package com.chakcaad.aethone.fox

import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.util.Base64

/// Test-only P-256 keys + a manifest builder that mirrors the Go canonical
/// encoder's field order (AETHONE-fox-core internal/manifest).
object FoxTestKeys {
    class Key(val pair: KeyPair) {
        val spkiB64: String = Base64.getEncoder().encodeToString(pair.public.encoded)
        val id: String = FoxManifestVerifier.keyIdOf(pair.public.encoded)
        val pinned = FoxPinnedKey(id, spkiB64)

        fun sign(raw: ByteArray, keyIdOverride: String = id): ByteArray {
            val s = Signature.getInstance("SHA256withECDSA").apply { initSign(pair.private); update(raw) }.sign()
            return """{"alg":"ECDSA_P256_SHA256","key_id":"$keyIdOverride","sig":"${Base64.getEncoder().encodeToString(s)}"}""".toByteArray()
        }
    }

    fun newKey(): Key = Key(KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair())

    const val NOW = 1_800_000_000L
    val H0 = "0".repeat(64)
    val H1 = "1".repeat(64)

    fun artifact(abi: String, sha: String = H0, size: Long = 10, minApi: Int = 24, minApp: Int = 8, url: String = "https://github.com/x/$abi.so") =
        """{"abi":"$abi","url":"$url","sha256":"$sha","size":$size,"min_api":$minApi,"min_app_version":$minApp,"page_align":16384}"""

    fun manifest(
        keyId: String,
        serial: Long = 5,
        expiresAt: Long = NOW + 3600,
        coreApi: Int = 1,
        revokedKeys: List<String> = emptyList(),
        revokedSerials: List<Long> = emptyList(),
        artifacts: List<String> = listOf(artifact("arm64-v8a"), artifact("x86_64", H1, minApi = 29)),
        version: String = "0.1.0-poc",
        revokedArtifacts: List<String>? = null,
    ): ByteArray = (
        """{"schema":1,"engine":"fox","key_id":"$keyId","serial":$serial,"version":"$version","core_api":$coreApi,""" +
            """"issued_at":${NOW - 10},"expires_at":$expiresAt,""" +
            """"source":{"repo":"https://github.com/CHAKCAAD/AETHONE-fox-core","commit":"${"a".repeat(40)}","upstream":"armanlife/arman-vpn-client@dbceb19e266d6e771a42dd1f144bc6d3a4e39dcc"},""" +
            """"revoked_key_ids":[${revokedKeys.joinToString(",") { "\"$it\"" }}],"revoked_serials":[${revokedSerials.joinToString(",")}],""" +
            """"artifacts":[${artifacts.joinToString(",")}]""" +
            (revokedArtifacts?.let { r -> ""","revoked_artifacts":[${r.joinToString(",") { "\"$it\"" }}]""" } ?: "") + "}"
        ).toByteArray()
}
