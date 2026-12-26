# Build AETHONE Locally (Android)

This guide describes the local Android build flow. Tool versions and native build scripts are pinned by the repository; use the versions listed here rather than substituting arbitrary newer releases.

> **Scope:** This document focuses on Android. The native build scripts use Bash and are intended to run in Linux, macOS, Git Bash, or WSL. A complete APK requires the native libraries and binaries as well as the Flutter application.

## 1. Build layout

The Android package combines two layers:

| Layer | Main outputs | Tooling |
|---|---|---|
| Native components | Aether, Psiphon, Lyrebird, Zeptun, and Lantern runtime files | Rust, Go, Zig, Android NDK |
| Flutter application | Debug or release APK | Flutter, Gradle, Android Gradle Plugin |

Build the native components first and stage their outputs under the ABI-specific directory in android/app/src/main/jniLibs/. Flutter and Gradle then package them into the APK.

## 2. Install the toolchain

Install Android Studio and the Android SDK. In SDK Manager, install:

- Android SDK Platform 36.
- Android SDK Build-Tools 36.0.0.
- Android NDK 26.3.11579264 (r26d).

Use JDK 17. Android Studio's bundled runtime is suitable for Gradle; for a separate JDK installation, use a JDK 17 distribution.

Install Flutter 3.47.9:

~~~bash
# Linux / macOS
git clone https://github.com/flutter/flutter.git -b 3.47.9 --depth 1 ~/flutter
export PATH="$HOME/flutter/bin:$PATH"

flutter doctor
~~~

On Windows, install Flutter using the official Windows instructions and run the native Bash scripts from Git Bash or WSL.

Install the native toolchain:

| Tool | Version |
|---|---:|
| Flutter | 3.47.9 |
| JDK | 17 |
| Android NDK | r26d (26.3.11579264) |
| Rust | 1.99.1 |
| cargo-ndk | 4.1.2 |
| Go (Aether / Psiphon / Lyrebird build) | 1.26.3 |
| Go (Lantern build) | 1.26.10 |
| Zig | 0.16.0 |

Add the tools to PATH. Install Rust Android targets:

~~~bash
rustup default 1.99.1
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
cargo install cargo-ndk --version 4.1.2
~~~

## 3. Clone and prepare the project

~~~bash
git clone https://github.com/CHAKCAAD/AETHONE.git
cd AETHONE
flutter pub get
~~~

For reproducible builds, check out the intended release tag or commit before building. The native source directories are part of the repository; a separate submodule initialization step is not required for the components described here.

Create or update android/local.properties with the paths on your machine:

~~~properties
sdk.dir=/absolute/path/to/Android/Sdk
flutter.sdk=/absolute/path/to/flutter
~~~

On Windows, use Windows paths and escape backslashes as required by Java properties syntax.

## 4. Build native components

The following example builds the arm64-v8a Android ABI:

~~~bash
bash scripts/build_native.sh \
  --abi arm64-v8a \
  --rust-target aarch64-linux-android \
  --goarch arm64 \
  --api 29 \
  --src-cache .native-cache \
  --out .native-out/arm64-v8a
~~~

For additional ABIs, use the matching Rust target and Go architecture documented by the build script. Building every ABI takes longer and is unnecessary when you only need an APK for one known device architecture.

Build the Lantern component as well:

~~~bash
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/26.3.11579264"

bash scripts/build_lantern.sh \
  --abi arm64-v8a \
  --goarch arm64 \
  --out out/lantern/arm64-v8a
~~~

The first native build can take considerable time because large Rust and Go dependencies must be compiled. Later builds may reuse caches.

## 5. Stage native outputs

The app expects native outputs under the ABI-specific jniLibs directory. For arm64-v8a, the required runtime files include the Aether library, the Psiphon and Lyrebird executables packaged under their expected names, the Zeptun JNI library, and the Lantern library.

Check the output paths printed by the build scripts and the matching CI workflow before copying files. Preserve the expected filenames and executable permissions for runtime binaries.

> **Important:** jniLibs may contain local build products and is ignored by Git. Back up existing files before replacing them. Do not remove the directory wholesale unless you have confirmed it contains only disposable generated outputs.

## 6. Build the APK

Run Flutter analysis and tests:

~~~bash
flutter analyze
flutter test
~~~

Build a debug APK for an ARM64 Android device:

~~~bash
flutter build apk --debug --target-platform android-arm64
~~~

The expected Flutter output is:

~~~text
build/app/outputs/flutter-apk/app-debug.apk
~~~

For a release build:

~~~bash
flutter build apk --release
~~~

A locally built release APK may not be signed with the official release key. Do not distribute it as an official release unless it has gone through the project's release-signing process.

## 7. Validate before installing

Before testing on a device, confirm that:

- flutter analyze completes without issues.
- flutter test passes.
- All required native outputs exist for the selected ABI.
- The APK contains the expected native libraries and executables.
- The build was produced from the intended branch, tag, or commit.

After installation, inspect **Settings → Core logs** in AETHONE. Keep the logs when reporting startup or connection failures.

## Troubleshooting

| Symptom | Checks |
|---|---|
| NDK not found or wrong version | Install NDK r26d (26.3.11579264) through SDK Manager. Check ANDROID_HOME and local.properties. |
| Aether library missing | Rebuild native components for the device ABI and confirm the output was staged under the matching jniLibs directory. |
| Psiphon or Lyrebird fails to start | Confirm the corresponding executable was built, copied, packaged, and retains the expected runtime permissions. |
| Zig version mismatch | Use the repository-pinned Zig 0.16.0 toolchain. |
| Gradle or dependency download fails | Check network/proxy access and retry without offline mode during initial dependency resolution. |
| APK installs but a protocol fails | Capture the AETHONE core log and compare the selected feature's status in docs/FEATURE_MATRIX.md. |

For a reproducible result, record the repository commit, toolchain versions, target ABI, and build command with every test report.
