package com.chakcaad.aethone.fox

/// Check → verify → download → stage → (activate when disconnected).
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
        store.recordTrust(v.manifest)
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
