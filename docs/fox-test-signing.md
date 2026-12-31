# Fixed TEST signing key for debug (.da / .dam / .dam2) builds

Purpose: every debug APK of an upgrade chain must be signed by the SAME
certificate, otherwise `adb install -r` is refused and the chain (B2, B5,
B15, B16, real legacy migration) cannot run on the existing install.

This key is a **test key only**: never the release key, never committed,
never pasted into chat or logs.

## Hard fact about the phone's current `.dam`

The `.dam` installed from run 51937860191 is signed with a per-runner AGP
debug key (certificate SHA-256 `d2e44b49ed5da27a01d8b37957c95080670ef113e82e795a8b4c152fb5020837`).
That runner's keystore no longer exists, so **no** future APK — fixed key or
not — can install over that `.dam` as an update. A fixed key fixes every
chain that STARTS after it is configured. The owner decides how the chain
restarts (for example a one-time reinstall of the test package, or a new
test package id); nothing is uninstalled or cleared without that decision.

## 1. Create the key (on your own computer, JDK `keytool`)

```bash
umask 077
keytool -genkeypair -v -storetype PKCS12 -keystore aethone-da-test.p12 \
  -alias aethone-da-test -keyalg EC -groupname secp256r1 -validity 10950 \
  -dname "CN=AETHONE DA TEST KEY, O=CHAKCAAD"
# Same password for store and key is fine for PKCS12 (you are prompted).
keytool -list -v -keystore aethone-da-test.p12 -alias aethone-da-test | grep 'SHA256:'
```

Record the SHA-256 certificate fingerprint WITHOUT colons, lowercase — that is
`expected_signer_sha256`. Keep `aethone-da-test.p12` and its password in your
password manager; losing it breaks the upgrade chain again.

## 2. Store it as repository secrets (GitHub CLI, values never echoed)

```bash
base64 -w0 aethone-da-test.p12 | gh secret set AETHONE_DA_KEYSTORE_B64 -R CHAKCAAD/AETHONE
gh secret set AETHONE_DA_KEYSTORE_PASSWORD -R CHAKCAAD/AETHONE   # prompts
gh secret set AETHONE_DA_KEY_ALIAS -R CHAKCAAD/AETHONE -b aethone-da-test
gh secret set AETHONE_DA_KEY_PASSWORD -R CHAKCAAD/AETHONE        # prompts
```

(or Settings → Secrets and variables → Actions → New repository secret).

## 3. Build with the gate on

Dispatch `android-debug.yml` with `signing=fixed-required` and
`expected_signer_sha256=<fingerprint>`:

* job `signing-preflight` prints set/unset for each of the four secrets
  (never a value) and fails in seconds if any is missing;
* the packaging gate fails if the APK's signer differs from the fingerprint.

### Signing modes (M4.6.2)

| `signing` | AETHONE_DA_* secrets | Key that signs the debug APK | Missing secret |
|---|---|---|---|
| `ephemeral` (**default**, and every push build) | **not referenced** by any step that runs | per-runner AGP debug key | n/a |
| `auto` (explicit opt-in, the old M3.2 default) | presence-checked, passed to Gradle | fixed key if all four exist, else per-runner key | silent fallback (by design of `auto`) |
| `fixed-required` (upgrade chains) | presence-checked, passed to Gradle | fixed key | preflight FAILS; packaging gate FAILS |
| `package=dam2` (any `signing`) | forced to `fixed-required` | fixed key | preflight FAILS; Gradle refuses `.dam2` |

Why `ephemeral` is the default: before M4.6.2 every run (all triggers) evaluated
the four secrets — in the workflow-level `DA_KEY_SOURCE`, in the preflight and in
the DA build step — even when nobody asked for a fixed key. Now every step that
references them carries `if: env.DA_SIGNING != 'ephemeral'` (secrets may not appear
in an `if:`; a step skipped by its `if:` is never evaluated), and
`scripts/check_debug_signing_secrets.py --selftest` (run first in
`signing-preflight`) fails the run if a secret becomes reachable on the ephemeral
path. The packaging gate also cross-checks `DA_KEY_SOURCE` against what Gradle
did (`build/app/signing/da-debug.p12` exists only when the fixed key was used).
`expected_signer_sha256` with `signing=ephemeral` is refused in the preflight (a
per-runner key can never match a pin). `build.gradle.kts` is unchanged.

## 4. The `.dam2` chain (M4.1, owner decision 2026-12-26 — option B)

The phone's `.dam` stays exactly as it is (never uninstalled, never cleared).
Fox testing moves to a NEW package `com.chakcaad.aethone.dam2`, label
«AETHONE DAM2», that installs beside `.da`, `.dam` and `.ahretest`.

* Dispatch `android-debug.yml` with `package=dam2`. The workflow forces
  `signing=fixed-required` for it (the `signing` input is ignored), and
  `build.gradle.kts` refuses a `.dam2` build without the fixed key — there is
  no per-runner-key fallback at either layer.
* versionCode = 1000000 + the workflow run number, so every later `.dam2`
  APK is an update (`adb install -r`), never a downgrade.
* The first `.dam2` build prints its certificate SHA-256; the owner commits it
  to `android/signing/dam2-signer.sha256`, after which CI rejects any `.dam2`
  APK signed by another certificate.
* Side-by-side gate (every DA package): provider authorities and declared
  permissions must be scoped under the package id; no sharedUserId.
* Android allows ONE active VPN per user profile: `.dam` and `.dam2` can be
  installed together, but only one of them can hold the VPN at a time (the
  other gets onRevoke). Both use loopback ports 1819–1826 (engines 1819–1822, HTTP fronts 1823/1825/1826, Fox 1824): do not run one in
  proxy mode while the other connects.
