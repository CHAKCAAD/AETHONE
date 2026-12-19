package com.chakcaad.aethone.fox

/// Check → verify → download → stage → (activate when disconnected).
/// After [Outcome.Activated] the caller restarts :fox (FoxCoreClient.healthCheck
/// does) — a loaded Go core is never replaced inside a running process.
/// A FoxVerifyException (signature/schema) is FoxFailure.SIGNATURE ⇒
/// REFUSE_INSTALL: nothing from that manifest is persisted.
/// Pure JVM orchestration; the Android caller supplies the device context,
/// the connection state and runs it off the main thread. The health check
/// (load + call into the core in :fox) is done by the caller through
/// [FoxCoreClient] and reported back with [FoxCoreStore.markHealthy] /
/// [FoxCoreStore.rollback].
class FoxCorePipeline(
    private val store: FoxCoreStore,
    private val verifier: FoxManifestVerifier,
    private val downloader: FoxCoreDownloader,
) {
    sealed class Outcome {
        data class UpToDate(val entry: FoxCoreEntry) : Outcome()
        data class Activated(val entry: FoxCoreEntry) : Outcome()
        data class Staged(val entry: FoxCoreEntry) : Outcome()
        /// The signed artifact for this device is rejected/quarantined here;
        /// nothing was downloaded. The current core (if any) stays.
        data class Refused(val sha256: String, val reason: String) : Outcome()
    }

    fun run(
        manifestUrl: String,
        signatureUrl: String,
        device: FoxDeviceContext,
        isConnected: () -> Boolean,
        progress: (Long, Long) -> Unit = { _, _ -> },
    ): Outcome {
        val raw = downloader.fetchSmall(manifestUrl, FoxManifestVerifier.MAX_MANIFEST_BYTES)
        val sig = downloader.fetchSmall(signatureUrl, 4096)
        // Exactly the bytes fetched are verified; nothing is re-serialised.
        val v = verifier.verify(raw, sig, store.trustState(), device)
        // Only now (signature valid) may anything from the manifest be persisted:
        // serial floor, revoked key ids, owner-revoked artifacts.
        store.recordTrust(v.manifest)
        if (store.isRejected(v.artifact.sha256)) return Outcome.Refused(v.artifact.sha256, "rejected")
        if (store.isQuarantined(v.artifact.sha256)) return Outcome.Refused(v.artifact.sha256, "quarantined")
        // Up to date only if the active file still hashes correctly; a damaged
        // or tampered active core is downloaded again (same signed bytes).
        store.active()?.let { if (it.sha256 == v.artifact.sha256 && store.activeForLoad() != null) return Outcome.UpToDate(it) }
        store.pending()?.let {
            if (it.sha256 == v.artifact.sha256) {
                return if (store.activate(isConnected()) == FoxCoreStore.Activation.ACTIVATED) Outcome.Activated(store.active()!!) else Outcome.Staged(it)
            }
        }
        val part = store.stagingFile(v.manifest.serial, v.artifact.abi)
        downloader.download(v.artifact.url, v.artifact.size, v.artifact.sha256, part, progress)
        val e = store.install(v, part)
        return when (store.activate(isConnected())) {
            FoxCoreStore.Activation.ACTIVATED -> Outcome.Activated(store.active()!!)
            else -> Outcome.Staged(e)
        }
    }
}
