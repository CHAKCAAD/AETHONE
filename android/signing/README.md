# Test-chain signer pins (public certificate fingerprints only)

`dam2-signer.sha256` — the SHA-256 of the certificate that signs every
`com.chakcaad.aethone.dam2` APK (apksigner `Signer #1 certificate SHA-256
digest`, 64 lowercase hex, no colons). It is a PUBLIC fingerprint, never a key.

* Absent: the next `.dam2` build is the chain's FIRST build. CI prints the
  certificate as a warning and in `build-report.txt` (`signer_sha256=`).
* Present: android-debug.yml fails any `.dam2` APK signed by another
  certificate, before it can reach a phone.

Changing this file (or the four `AETHONE_DA_*` secrets) breaks the `.dam2`
update chain and needs the owner's explicit decision (2026-12-26 rule 9).
