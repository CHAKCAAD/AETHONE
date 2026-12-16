package com.chakcaad.aethone.fox

/// TEST manifest-signing public keys for the Milestone-1 PoC — DEBUG SOURCE
/// SET ONLY (never compiled into a release build). Generated 2026-12-16 with
/// `foxsign keygen` in the offline sandbox; the private halves exist only
/// outside every repository and are NOT production keys. They sign the PoC
/// manifest of AETHONE-fox-core v0.1.0-poc (serial 1).
object FoxDebugKeys {
    val TEST: List<FoxPinnedKey> = listOf(
        FoxPinnedKey(
            "fox-71e4a0bd89bc0142",
            "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEiEdTilONEamj8TxJ4OBRTXK0XOIVY4rVGNrvnALTH7f0dhQTa4eAKraZ5mre7odbuff6dZy28rCWBF5xpyr5sw==",
        ),
        FoxPinnedKey(
            "fox-a6a177b18def9d12",
            "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE5qj8mvV6i4QicN1OEftEodCRW5KH3122X0mS1go8I12rpT1FKd4AZo6RX0oSuTxbL7baQiMMNVQD+IeVj2qFJQ==",
        ),
    )

    const val POC_BASE = "https://github.com/CHAKCAAD/AETHONE-fox-core/releases/download/v0.1.0-poc"
}
