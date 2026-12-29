# Fox core under R8 / ProGuard (M4.3 Workstream C2)

Status: rules + CI check added on `fox-m4.3-hard`. Evidence: see "CI evidence" below.

## 1. The exact JNI surface

Source of truth: `AETHONE-fox-core` `cmd/libfoxcore/jni.c` (read at `2ebf39d`) and
`android/app/src/main/kotlin/com/chakcaad/aethone/fox/FoxNative.kt`.

| Kotlin (`object FoxNative`, `@JvmStatic external fun`) | JNI symbol exported by `libfoxcore.so` | core |
|---|---|---|
| `nativeVersion(): String` | `Java_com_chakcaad_aethone_fox_FoxNative_nativeVersion` | api 1, 2 |
| `nativeApiLevel(): Int` | `…_nativeApiLevel` | api 1, 2 |
| `nativeStart(String): String` | `…_nativeStart` | api 1, 2 |
| `nativeStop(): String` | `…_nativeStop` | api 1, 2 |
| `nativeStatus(): String` | `…_nativeStatus` | api 1, 2 |
| `nativeRefresh(String): String` | `…_nativeRefresh` | api 2 |
| `nativeTakeCredential(): String` | `…_nativeTakeCredential` | api 2 |
| `nativeAckCredential(String): String` | `…_nativeAckCredential` | api 2 rev 2.1 |

* Binding is by **static name** (`Java_<class>_<method>`): there is no `JNI_OnLoad`
  and no `RegisterNatives`, so the JVM resolves each method lazily by the exact
  class name `com.chakcaad.aethone.fox.FoxNative` and the exact method name.
* **No callbacks from native into Java/Kotlin**: `jni.c` and the Go sources contain no
  `FindClass`, `GetMethodID`, `GetStaticMethodID` or `Call*Method`. The only JNI
  calls are `NewStringUTF`, `GetStringUTFChars`, `ReleaseStringUTFChars`.
* Measured exports: PoC `0.1.0-poc` exported the five api-1 symbols; the
  pinned `0.2.0-guardian.1` (M4.3 sync lock, all three ABIs, attested release
  assets) exports all eight, incl. `nativeRefresh`, `nativeTakeCredential` and
  `nativeAckCredential`. `scripts/fox_r8_check.py` reads them from the ELF `.dynsym`.
* Other by-name references: `FoxCoreService` (manifest, `:fox`) and the debug-only
  `FoxPocReceiver` are manifest components, kept by AAPT2's generated rules; the
  `ComponentName` in `FoxCoreClient` uses `FoxCoreService::class.java.name`, which
  R8 rewrites consistently. IPC uses `Messenger`/`Bundle` string keys only — no
  reflection, no Parcelable classes.

## 2. Rule (`android/app/proguard-rules.pro`)

```
-keep,includedescriptorclasses class com.chakcaad.aethone.fox.FoxNative {
    native <methods>;
}
```

Why this and nothing wider:

* AGP's `proguard-android-optimize.txt` already has
  `-keepclasseswithmembernames,includedescriptorclasses class * { native <methods>; }`,
  which keeps names **if** a native survives shrinking, but still lets R8 *remove* a
  native nobody calls yet (e.g. an api-2 entry point before its caller lands).
  The explicit `-keep` pins the class name and all eight natives, so the surface is
  deterministic and the CI check can require every `external fun`.
* No package wildcard (`com.chakcaad.aethone.fox.**`) and no `-keep class **`:
  everything else in Fox is shrunk/obfuscated normally. The rule does not touch
  AHRE, IAPE, Supervisor, zeptun or any other engine's rules.

## 3. Is R8 on?

`android/app/build.gradle.kts` does not set `isMinifyEnabled`; the Flutter Gradle
plugin enables R8 + resource shrinking for `release` by default (that is why the
existing zeptun `Zeptun.route` rule was needed in v1.1.0). The `debug` (.da/.dam/.dam2)
builds are **not** minified. The CI job proves the release state per run (row `R0`:
an R8 `mapping.txt` exists).

## 4. CI check (`android-debug.yml`)

* Job **`fox-r8`** (every run, independent of the native cores):
  1. stages `libfoxcore.so` for arm64-v8a + x86_64 from `android/fox-core.lock`
     (sha256-checked by `scripts/stage-fox-core.sh`);
  2. `flutter build apk --release --target-platform android-arm64` (no secret is
     passed: signed with the per-runner debug key; release signing untouched);
  3. a **minified `.da` debug** x86_64 APK via the CI-only init script
     `scripts/fox-r8-minify-debug.init.gradle` (`--init-script`; same ProGuard
     files as release; `build.gradle.kts` unchanged);
  4. `dexdump` of every `classes*.dex` + `scripts/fox_r8_check.py`:
     `R0` R8 ran · `L0/L1` core packaged and sha256 = lock · `R1` class present
     unrenamed · `R2` every `external fun` present + `NATIVE` · `R3` every `Java_*`
     export of the staged core resolves · `R4` exports name only `FoxNative` ·
     `R5` mapping maps class + natives to themselves · `I1` info: natives the core
     does not export (api-1 PoC; lazily resolved, guarded by `FoxNative`).
     Generic over the lock. M4.3 sync: the job stages through the attested gate
     (`stage-fox-core.sh`, `GH_TOKEN`), reads the mode's lock, and with a
     `core_api=2` lock adds `R6`: `nativeRefresh`, `nativeTakeCredential`,
     `nativeAckCredential` exported by every staged core AND native/unrenamed
     in dex (`--require-export`); a non-api-2 lock is a FAIL.
* Job **`fox-r8-emulator`** (dispatch with `fox_emulator=true`): installs the
  minified x86_64 APK, loads `libfoxcore.so` in `:fox` and calls `nativeVersion`,
  `nativeApiLevel`, `nativeStatus`, `nativeStart`, `nativeStop` through the
  debug-only, DUMP-gated `FoxPocReceiver` (direct mode, no network), plus the
  1824 Shield rows of `docs/FOX-SHIELD.md` (`scripts/fox-r8-emulator.sh`).

`python3 scripts/fox_r8_check.py --selftest` covers the parser and every FAIL path
(renamed class, removed native, export naming another class, renamed mapping,
required native missing from the core or from dex).

## 5. CI evidence

Filled in by the M4.3 C report (run ids, rows).
