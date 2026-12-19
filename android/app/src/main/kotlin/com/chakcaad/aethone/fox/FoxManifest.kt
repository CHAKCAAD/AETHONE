package com.chakcaad.aethone.fox

import com.chakcaad.aethone.shield.MiniJson

/// Fox core manifest, schema 1 — the Kotlin mirror of
/// AETHONE-fox-core/internal/manifest (Go). Parsed ONLY after the detached
/// signature over the exact downloaded bytes has verified
/// ([FoxManifestVerifier]); this file never re-serialises anything that is
/// later verified. Pure JVM (unit-testable without Android).
data class FoxArtifact(
    val abi: String,
    val url: String,
    val sha256: String,
    val size: Long,
    val minApi: Int,
    val minAppVersion: Int,
    val pageAlign: Int,
)

data class FoxManifest(
    val schema: Int,
    val engine: String,
    val keyId: String,
    val serial: Long,
    val version: String,
    val coreApi: Int,
    val issuedAt: Long,
    val expiresAt: Long,
    val sourceRepo: String,
    val sourceCommit: String,
    val upstream: String,
    val revokedKeyIds: List<String>,
    val revokedSerials: List<Long>,
    val artifacts: List<FoxArtifact>,
    /// Owner revocation of specific artifacts (sha256 hex). OPTIONAL field
    /// (absent = empty), so M1 manifests verify unchanged. Only honoured
    /// because it is inside the signed bytes (see FoxFailure.OWNER_REVOKED).
    val revokedArtifacts: List<String> = emptyList(),
)

/// The detached signature file `fox-manifest.json.sig`.
data class FoxEnvelope(val alg: String, val keyId: String, val sigDer: ByteArray)

internal object FoxManifestParser {
    private val HEX64 = Regex("^[0-9a-f]{64}$")
    private val KEY_ID = Regex("^fox-[0-9a-f]{16}$")
    val KNOWN_ABIS = setOf("arm64-v8a", "armeabi-v7a", "x86_64")
    const val MAX_ARTIFACT_BYTES = 64L * 1024 * 1024

    class Invalid(msg: String) : IllegalArgumentException(msg)

    private fun Map<*, *>.str(k: String): String = this[k] as? String ?: throw Invalid("missing string $k")
    private fun Map<*, *>.long(k: String): Long = (this[k] as? Long) ?: throw Invalid("missing integer $k")
    private fun Map<*, *>.int(k: String): Int {
        val v = long(k)
        if (v < Int.MIN_VALUE || v > Int.MAX_VALUE) throw Invalid("int out of range $k")
        return v.toInt()
    }
    private fun Map<*, *>.list(k: String): List<*> = this[k] as? List<*> ?: throw Invalid("missing array $k")

    fun envelope(bytes: ByteArray): FoxEnvelope {
        if (bytes.isEmpty() || bytes.size > 4096) throw Invalid("envelope size")
        val m = MiniJson.parse(String(bytes, Charsets.UTF_8), 4) as? Map<*, *> ?: throw Invalid("envelope not an object")
        val sig = try {
            FoxBytes.base64Decode(m.str("sig"))
        } catch (e: IllegalArgumentException) {
            throw Invalid("sig not base64")
        }
        return FoxEnvelope(m.str("alg"), m.str("key_id"), sig)
    }

    fun manifest(bytes: ByteArray): FoxManifest {
        val m = MiniJson.parse(String(bytes, Charsets.UTF_8), 8) as? Map<*, *> ?: throw Invalid("manifest not an object")
        val src = m["source"] as? Map<*, *> ?: throw Invalid("missing source")
        val arts = m.list("artifacts").map { a ->
            val o = a as? Map<*, *> ?: throw Invalid("artifact not an object")
            FoxArtifact(o.str("abi"), o.str("url"), o.str("sha256"), o.long("size"), o.int("min_api"), o.int("min_app_version"), o.int("page_align"))
        }
        val mf = FoxManifest(
            schema = m.int("schema"), engine = m.str("engine"), keyId = m.str("key_id"), serial = m.long("serial"),
            version = m.str("version"), coreApi = m.int("core_api"), issuedAt = m.long("issued_at"), expiresAt = m.long("expires_at"),
            sourceRepo = src.str("repo"), sourceCommit = src.str("commit"), upstream = src.str("upstream"),
            revokedKeyIds = m.list("revoked_key_ids").map { it as? String ?: throw Invalid("revoked_key_ids") },
            revokedSerials = m.list("revoked_serials").map { it as? Long ?: throw Invalid("revoked_serials") },
            artifacts = arts,
            revokedArtifacts = (m["revoked_artifacts"] ?: emptyList<Any>()).let { v ->
                (v as? List<*> ?: throw Invalid("revoked_artifacts")).map { it as? String ?: throw Invalid("revoked_artifacts") }
            },
        )
        validate(mf)
        return mf
    }

    fun validate(m: FoxManifest) {
        if (m.schema != 1 || m.engine != "fox") throw Invalid("schema/engine")
        if (!KEY_ID.matches(m.keyId)) throw Invalid("key_id format")
        if (m.serial < 1 || m.version.isEmpty() || m.coreApi < 1) throw Invalid("serial/version/core_api")
        if (m.expiresAt <= m.issuedAt) throw Invalid("expires_at")
        if (m.artifacts.isEmpty()) throw Invalid("no artifacts")
        if (m.revokedArtifacts.size > 256 || m.revokedArtifacts.any { !HEX64.matches(it) }) throw Invalid("revoked_artifacts")
        if (m.artifacts.any { it.sha256 in m.revokedArtifacts }) throw Invalid("manifest revokes its own artifact")
        val seen = HashSet<String>()
        for (a in m.artifacts) {
            if (a.abi !in KNOWN_ABIS || !seen.add(a.abi)) throw Invalid("abi ${a.abi}")
            if (!a.url.startsWith("https://")) throw Invalid("artifact url must be https")
            if (!HEX64.matches(a.sha256)) throw Invalid("sha256")
            if (a.size <= 0 || a.size > MAX_ARTIFACT_BYTES) throw Invalid("size")
            if (a.minApi < 21 || a.minAppVersion < 0) throw Invalid("min_api/min_app_version")
            if (a.pageAlign < 16384) throw Invalid("page_align")
        }
    }
}
