import java.security.MessageDigest
import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// AHRE Device Acceptance «Build B» switch (debug build type only).
val ahreTest: Boolean = (project.findProperty("ahreTest") as String?) == "true"

android {
    namespace = "com.chakcaad.aethone"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // AGP 9 disables buildFeatures.resValues BY DEFAULT (the phase-2 CI
    // failure: "Build Type debug contains custom resource values, but the
    // feature is disabled") — the DA variant's resValue app_name needs the
    // feature explicitly back on.
    buildFeatures {
        resValues = true
    }

    defaultConfig {
        applicationId = "com.chakcaad.aethone"
        // minSdk 24 = the recorded CANDIDATE (workflow env note + employer note
        // 2026-10-31): Flutter 3.47.9 default IS 24, but it stays CANDIDATE —
        // symbol-level proof vs bionic API 24 + runtime proof at API 24 are
        // NOT TESTED until M2 wires the native engines into the app.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Fox cycle 2: instrumented tests (src/androidTest) — the real
        // AndroidKeyStore cipher + vault I/O on an emulator (android-debug.yml
        // job fox-emulator, dispatch-only). No effect on the app APK.
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    // Signing-key rotation (Family Shield phase 2, owner decision
    // 2026-11-26): the release key that used to be committed here is
    // COMPROMISED (keystore + passwords are public in git history) and must
    // never sign a new build. The release key now comes ONLY from four
    // environment variables (GitHub Actions secrets, see
    // docs/signing-key-rotation.md):
    //   AETHONE_KEYSTORE_B64       base64 of the PKCS12 keystore
    //   AETHONE_KEYSTORE_PASSWORD  store password
    //   AETHONE_KEY_ALIAS          key alias
    //   AETHONE_KEY_PASSWORD       key password
    // All four present -> the release build is signed with that key.
    // Any missing -> the release build is DEBUG-signed and is NOT a release
    // candidate (CI marks it so). There is no other fallback.
    signingConfigs {
        // M2.0b: OPTIONAL fixed key for the DEBUG (DA) variant only, so a newer
        // test APK installs over an older one with `adb install -r` (keeping
        // the app data and the Fox trust floor). Without all four variables the
        // debug variant keeps AGP's per-machine debug key (a new key on every CI
        // runner). This key is a TEST key: never a release key, never committed.
        //   AETHONE_DA_KEYSTORE_B64 / AETHONE_DA_KEYSTORE_PASSWORD /
        //   AETHONE_DA_KEY_ALIAS / AETHONE_DA_KEY_PASSWORD
        val daB64 = System.getenv("AETHONE_DA_KEYSTORE_B64")
        val daPass = System.getenv("AETHONE_DA_KEYSTORE_PASSWORD")
        val daAlias = System.getenv("AETHONE_DA_KEY_ALIAS")
        val daKeyPass = System.getenv("AETHONE_DA_KEY_PASSWORD")
        if (!daB64.isNullOrBlank() && !daPass.isNullOrEmpty() && !daAlias.isNullOrBlank() && !daKeyPass.isNullOrEmpty()) {
            val daFile = layout.buildDirectory.file("signing/da-debug.p12").get().asFile
            daFile.parentFile.mkdirs()
            daFile.writeBytes(Base64.getMimeDecoder().decode(daB64.trim()))
            create("daDebug") {
                storeFile = daFile
                storeType = "PKCS12"
                storePassword = daPass
                keyAlias = daAlias
                keyPassword = daKeyPass
            }
        }
        val ksB64 = System.getenv("AETHONE_KEYSTORE_B64")
        val ksPass = System.getenv("AETHONE_KEYSTORE_PASSWORD")
        val keyAlias = System.getenv("AETHONE_KEY_ALIAS")
        val keyPass = System.getenv("AETHONE_KEY_PASSWORD")
        if (!ksB64.isNullOrBlank() && !ksPass.isNullOrEmpty() && !keyAlias.isNullOrBlank() && !keyPass.isNullOrEmpty()) {
            val ksFile = layout.buildDirectory.file("signing/release.p12").get().asFile
            ksFile.parentFile.mkdirs()
            ksFile.writeBytes(Base64.getMimeDecoder().decode(ksB64.trim()))
            create("release") {
                storeFile = ksFile
                storeType = "PKCS12"
                storePassword = ksPass
                this.keyAlias = keyAlias
                keyPassword = keyPass
            }
        }
    }

    buildTypes {
        release {
            // Secrets present -> the rotated release key; otherwise the
            // debug key (NOT a release candidate). Never the old key.
            signingConfig = signingConfigs.findByName("release")
                ?: signingConfigs.getByName("debug")
            // v1.1.0 — keep the JNI callback surface (see proguard-rules.pro:
            // libzeptun-jni resolves Zeptun.route by name; R8 stripped it).
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            // The launcher label of the MAIN package (the manifest reads
            // @string/app_name so the DA variant below can differ).
            resValue("string", "app_name", "AETHONE")
        }
        debug {
            // DA — Device-Acceptance (the 2026-11-08 precedent, now in the
            // standard low-change form): the debug variant installs BESIDE
            // the main app under its own package id com.chakcaad.aethone.da
            // and its own label. The main applicationId above is NEVER
            // touched — release builds stay com.chakcaad.aethone.
            //
            // Suffix-safety review (PHASE 2, 2026-11-09): the manifest has
            // NO provider authorities, NO deep links and NO custom
            // permissions; both services use RELATIVE class names and are
            // not exported; the DISCONNECT action string is app-internal
            // (never cross-app). Nothing else resolves the package id at
            // build time.
            //
            // M2.0b: Gradle property aethoneDaSuffix (CI: env
            // ORG_GRADLE_PROJECT_aethoneDaSuffix) selects ".da" (default) or
            // ".dam", a second test package that installs BESIDE .da with its
            // own data (same code). The only authority is
            // ${applicationId}.updater.fileprovider, so it stays unique.
            //
            // AHRE Device Acceptance «Build B» (owner decision 2026-12-18):
            // `flutter build apk --debug -P ahreTest=true` (with the
            // AHRE_* dart-defines) installs as its OWN package beside both
            // the main app and DA — com.chakcaad.aethone.ahretest, label
            // «AETHONE AHRE TEST», version suffix -ahre-NOT-A-RELEASE. Same
            // suffix-safety review as DA above; debug-signed; release builds
            // never read the property (and refuse it, see below).
            // M4.1 sync: ahreTest and a non-default aethoneDaSuffix are
            // mutually exclusive (one package identity per build).
            val daSuffix = (project.findProperty("aethoneDaSuffix") as String?)?.trim().takeUnless { it.isNullOrEmpty() } ?: ".da"
            // M4.1 (owner decision 2026-12-26, option B): ".dam2" =
            // com.chakcaad.aethone.dam2, a NEW parallel Fox test package that
            // never touches the existing .dam install. It is FIXED-KEY ONLY:
            // without the four AETHONE_DA_* variables the build fails here
            // (no AGP per-machine key, ever), so the very first .dam2 APK and
            // every later one share one certificate.
            require(daSuffix == ".da" || daSuffix == ".dam" || daSuffix == ".dam2") { "aethoneDaSuffix must be .da, .dam or .dam2 (got $daSuffix)" }
            if (ahreTest) {
                require(daSuffix == ".da") { "ahreTest=true cannot be combined with aethoneDaSuffix=$daSuffix" }
                applicationIdSuffix = ".ahretest"
                versionNameSuffix = "-ahre-NOT-A-RELEASE"
                resValue("string", "app_name", "AETHONE AHRE TEST")
            } else {
                applicationIdSuffix = daSuffix
                versionNameSuffix = "-" + daSuffix.removePrefix(".")
                resValue("string", "app_name", when (daSuffix) { ".da" -> "AETHONE DA"; ".dam" -> "AETHONE DAM"; else -> "AETHONE DAM2" })
            }
            signingConfig = if (daSuffix == ".dam2") {
                signingConfigs.findByName("daDebug")
                    ?: throw GradleException(".dam2 is fixed-key only: set all four AETHONE_DA_* variables (no per-machine debug key fallback)")
            } else {
                signingConfigs.findByName("daDebug") ?: signingConfigs.getByName("debug")
            }
        }
    }

    // M2 (engine wiring): the packaged native libraries must be EXTRACTED to
    // nativeLibraryDir — Aether spawns the lyrebird PT binary from there
    // (exec needs a real file with the exec bit; in-APK loading cannot be
    // exec'd). libaether.so / libzeptun-jni.so load fine either way.
    packaging {
        jniLibs {
            useLegacyPackaging = true
            // M3.1: the bundled Fox core ships BYTE-IDENTICAL to the sha256 pinned
            // in android/fox-core.lock (the CI gate compares the APK entry to it).
            // AGP's strip<Variant>DebugSymbols runs the NDK's llvm-strip
            // --strip-unneeded on every native lib; on libfoxcore.so (no .symtab,
            // no .debug_*) it only rewrites ~309 bytes of section-header tail,
            // size unchanged, sha 81e0addc… -> 593810906…  (CI run 51933180448;
            // reproduced byte-exact with llvm-strip 19 --strip-unneeded).
            // Exempt ONLY the Fox core; every other native lib keeps AGP's
            // default stripping. Do not widen this pattern.
            keepDebugSymbols += "**/libfoxcore.so"
        }
    }
}

// AHRE Build B guard: a release task with -P ahreTest is a mistake — fail
// the build instead of producing anything (the Dart side is release-proof
// on its own; this keeps the package id / label separation honest too).
// M4.1 .dam2 upgrade chain: every .dam2 APK must carry a versionCode higher
// than the last one, or `adb install -r` / the package installer refuses the
// update as a downgrade. CI passes -PaethoneDaVersionCode (1000000 + the
// workflow's run_number, monotonic for this workflow file); it applies to the
// DEBUG variant only and must exceed pubspec's code. Absent: unchanged.
val daVersionCode: Int? = (project.findProperty("aethoneDaVersionCode") as String?)?.trim()?.takeIf { it.isNotEmpty() }?.let {
    it.toIntOrNull()?.takeIf { v -> v in 1..2_100_000_000 } ?: throw GradleException("aethoneDaVersionCode must be an integer 1..2100000000 (got $it)")
}
androidComponents {
    onVariants(selector().withBuildType("debug")) { variant ->
        daVersionCode?.let { code ->
            variant.outputs.forEach { out ->
                val base = out.versionCode.orNull ?: 0
                if (code <= base) throw GradleException("aethoneDaVersionCode $code must be > the pubspec versionCode $base")
                out.versionCode.set(code)
            }
        }
    }
}

// M4.3 supply gate, Gradle side: whatever puts a libfoxcore.so into
// src/main/jniLibs (CI staging, a local copy, another workflow), it is packaged
// ONLY if its bytes are the lock's for that ABI. The lock is the one
// scripts/stage-fox-core.sh used (FOX_CORE_LOCK_MODE: release default ->
// android/fox-core.lock; ci-artifact -> the TEMPORARY android/fox-core.ci-artifact.lock).
// Provenance (attestation) is the stage script's job; this re-checks bytes for
// every variant/ABI before AGP merges native libraries. No file -> no-op.
// M4.6.2: the Fox core CHANNEL is a build-time choice, never a runtime one.
//   release  (default) — android/fox-core.lock, staged into src/main/jniLibs;
//   dev-api2           — android/fox-core.dev-api2.lock (unreleased Core API 2
//                        rev 2.2 + 2.3-draft), staged into src/foxcore-dev-api2/
//                        jniLibs and packaged ONLY into the debug build type.
// -PfoxCoreChannel=dev-api2 selects it; any release/profile task is then refused.
// Each channel brings its own FoxCoreBuildPin (src/foxcore-<channel>/kotlin);
// release/profile ALWAYS compile the release one. There is no fallback: a dev
// build without the staged dev core fails at verifyFoxCoreJniLibs (or loads
// nothing → E_NO_CORE), and a dev build never packages the release core.
val foxCoreChannel: String = (project.findProperty("foxCoreChannel") as String?)?.takeIf { it.isNotBlank() } ?: "release"
if (foxCoreChannel != "release" && foxCoreChannel != "dev-api2") throw GradleException("foxCoreChannel must be release or dev-api2 (got $foxCoreChannel)")
val foxDevCore: Boolean = foxCoreChannel == "dev-api2"
android {
    sourceSets {
        getByName("debug") {
            kotlin.srcDir("src/foxcore-$foxCoreChannel/kotlin")
            if (foxDevCore) jniLibs.srcDir("src/foxcore-dev-api2/jniLibs")
        }
        // release + Flutter's profile build type: always the release pin.
        matching { it.name == "release" || it.name == "profile" }.configureEach {
            kotlin.srcDir("src/foxcore-release/kotlin")
        }
    }
}
val foxCoreLockMode: String = if (foxDevCore) "dev-api2" else (System.getenv("FOX_CORE_LOCK_MODE")?.takeIf { it.isNotBlank() } ?: "release")
// M4.5: "harness" = the dispatch-only fox-harness emulator job packages a TEST
// build of the core (capability test_harness, loopback fake Mozilla). Its lock
// is generated by that job outside the repository (FOX_HARNESS_LOCK, absolute
// path, `mode=harness-test-only`); the mode refuses every non-debug variant
// (taskGraph check below) and the app refuses that core in a non-debuggable
// build at load (FoxBundledCore.contractProblem).
val foxCoreLock: File = when (foxCoreLockMode) {
    "ci-artifact" -> rootProject.file("fox-core.ci-artifact.lock")
    "harness" -> File(System.getenv("FOX_HARNESS_LOCK") ?: "/nonexistent/FOX_HARNESS_LOCK-not-set")
    "dev-api2" -> rootProject.file("fox-core.dev-api2.lock")
    else -> rootProject.file("fox-core.lock")
}
// M4.5: every source set's jniLibs (src/main, src/debug, …), not only src/main:
// a libfoxcore.so in another source set is merged into that variant too.
val foxJniLibDirs: List<File> = file("src").listFiles()?.map { File(it, "jniLibs") }?.filter { it.isDirectory } ?: emptyList()
val verifyFoxCoreJniLibs = tasks.register("verifyFoxCoreJniLibs") {
    description = "Refuses any libfoxcore.so in src/*/jniLibs that is not the fox-core lock's bytes"
    val lockFile = foxCoreLock
    val dirs = foxJniLibDirs
    val mode = foxCoreLockMode
    val devDir = file("src/foxcore-dev-api2/jniLibs")
    doLast {
        val found = dirs.flatMap { d -> d.walkTopDown().filter { it.isFile && it.name.startsWith("libfoxcore") }.toList() }
        // M4.6.2: exactly one channel's cores on disk — never both, never the wrong place.
        val inDev = found.filter { it.absolutePath.startsWith(devDir.absolutePath + File.separator) }
        if (mode == "dev-api2") {
            if (inDev.isEmpty()) throw GradleException("foxCoreChannel=dev-api2 but no dev core staged in $devDir (scripts/stage-fox-core.sh with FOX_CORE_LOCK_MODE=dev-api2); refusing — no fallback to the release core")
            if (found.size != inDev.size) throw GradleException("foxCoreChannel=dev-api2 but another libfoxcore.so is on disk outside $devDir: ${(found - inDev.toSet()).joinToString()} — two cores would be ambiguous")
        } else if (inDev.isNotEmpty()) {
            throw GradleException("a dev-api2 core is staged in $devDir but the channel is release: remove it (it is never packaged into a release-channel build)")
        }
        if (found.isEmpty()) return@doLast
        if (mode != "release" && mode != "ci-artifact" && mode != "harness" && mode != "dev-api2") throw GradleException("FOX_CORE_LOCK_MODE must be release, ci-artifact, harness or dev-api2 (got $mode)")
        if (!lockFile.isFile) throw GradleException("fox core lock missing: $lockFile")
        val lines = lockFile.readLines().map { it.trim() }.filter { it.isNotEmpty() && !it.startsWith("#") }
        val wantMode = when (mode) { "ci-artifact" -> "ci-artifact-temporary"; "harness" -> "harness-test-only"; "dev-api2" -> "dev-api2-debug-only"; else -> "release" }
        if ("mode=$wantMode" !in lines) throw GradleException("${lockFile.name} is not a '$wantMode' lock")
        val abis = lines.filter { '=' !in it }.map { it.split(Regex("\\s+")) }
        for (f in found) {
            val abi = f.parentFile.name
            if (f.name != "libfoxcore.so") throw GradleException("unexpected Fox core file $f")
            if (mode == "harness" && f.parentFile.parentFile.parentFile.name != "main") throw GradleException("harness core outside src/main/jniLibs: $f")
            val l = abis.firstOrNull { it.size == 4 && it[0] == abi } ?: throw GradleException("$abi/libfoxcore.so: ABI not in ${lockFile.name}")
            val sha = MessageDigest.getInstance("SHA-256").digest(f.readBytes()).joinToString("") { b -> "%02x".format(b) }
            if (sha != l[1] || f.length() != l[2].toLong()) throw GradleException("$abi/libfoxcore.so sha256 $sha (${f.length()} B) != ${lockFile.name} ${l[1]} (${l[2]} B): refusing to package an unverified Fox core")
            logger.lifecycle("fox core $abi: $sha = ${lockFile.name} ($wantMode)")
        }
    }
}
gradle.taskGraph.whenReady {
    if (foxCoreLockMode == "harness" && allTasks.any { it.project == project && Regex("^(assemble|bundle|package|merge)(Release|Profile).*").matches(it.name) }) {
        throw GradleException("FOX_CORE_LOCK_MODE=harness is debug-only: refusing a release/profile build with a test-harness Fox core")
    }
    if (foxDevCore && allTasks.any { it.project == project && Regex("^(assemble|bundle|package|merge|compile|minify)(Release|Profile).*").matches(it.name) }) {
        throw GradleException("foxCoreChannel=dev-api2 is debug-only: refusing a release/profile build with the unreleased Core API 2 dev core")
    }
}
tasks.configureEach {
    if (name.startsWith("merge") && name.endsWith("JniLibFolders")) dependsOn(verifyFoxCoreJniLibs)
}

gradle.taskGraph.whenReady {
    if (ahreTest && allTasks.any { it.project == project && Regex("^(assemble|bundle|package)Release$").matches(it.name) }) {
        throw GradleException("ahreTest=true is debug-only: refusing a release build (AHRE Build B is NOT-A-RELEASE)")
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // M2: NotificationCompat + ServiceCompat for the VpnService foreground
    // notification (specialUse type gating per API level).
    implementation("androidx.core:core-ktx:1.13.1")
    // M4.6.1: Fox native sign-in WebView bridge (WebMessageListener with an
    // exact origin rule, document-start script, isolated profile). DEBUG
    // ONLY — the sign-in screen exists only in the debug source set; a
    // release APK never contains it (FoxSignInSecurityTest.releaseCannotContainOrStartTheSignIn).
    debugImplementation("androidx.webkit:webkit:1.12.1")
    // v1.1.0 — JVM unit tests of the hybrid-routing policy engine
    // (src/test/kotlin; run by CI's android-apk job).
    testImplementation("junit:junit:4.13.2")
    // TrafficMeterTest: real Context / BroadcastReceiver / SQLite lifecycle.
    testImplementation("org.robolectric:robolectric:4.14.1")
    // Fox cycle 2: instrumented row I1 (docs/M4-A1-VAULT.md §8.3), pinned;
    // resolved only when the androidTest APK is built (fox-emulator job).
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test:core:1.6.1")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation("junit:junit:4.13.2")
}

flutter {
    source = "../.."
}

// CI evidence: every JVM unit test prints its own PASSED / SKIPPED /
// FAILED line, so the routing suites the workflows select with --tests
// (HybridPolicyTest, HybridAppSelectionBoundaryTest, …) are countable
// from the job log itself. Logging only — no test, filter or task changes.
tasks.withType<Test>().configureEach {
    testLogging {
        events("passed", "skipped", "failed")
        exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL
    }
}

// M4 S3: the Fox JVM suite (`--tests 'com.chakcaad.aethone.fox.*'`) needs no
// Android runtime and no returnDefaultValues. Its one native test,
// FoxNativeHostSmokeTest, SKIPS (JUnit Assume) unless a host build of the
// core is named: `-Pfox.hostlib=/abs/libfoxcore-host.so` is forwarded as the
// system property it reads. Absent ⇒ nothing is set; no other suite reads it.
tasks.withType<Test>().configureEach {
    (project.findProperty("fox.hostlib") as String?)?.takeIf { it.isNotBlank() }?.let { systemProperty("fox.hostlib", it) }
}
