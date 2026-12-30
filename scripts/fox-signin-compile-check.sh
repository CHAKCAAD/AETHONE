#!/bin/bash
# M4.6.1: compile-only check of the debug-source-set Fox sign-in Activity
# (src/debug/kotlin/com/chakcaad/aethone/fox/signin/*.kt) for machines without
# Gradle. Needs the fox main classes from scripts/fox-jvm-tests.sh (OUT_DIR/main),
# ANDROID_JAR (platforms/android-36/android.jar), KT_DIR (as fox-jvm-tests.sh) and
# WEBKIT_JAR = classes.jar of androidx.webkit:webkit:1.12.1 (the debugImplementation
# pinned in android/app/build.gradle.kts). Compiles; runs nothing.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
KT=${KT_DIR:?set KT_DIR}; OUT=${OUT_DIR:?set OUT_DIR}
KCP=$KT/kotlin-compiler-embeddable-2.4.0.jar:$KT/kotlin-stdlib-2.4.0.jar:$KT/kotlin-script-runtime-2.4.0.jar:$KT/kotlin-reflect-2.4.0.jar:$KT/kotlin-daemon-embeddable-2.4.0.jar:$KT/trove4j-1.0.20200330.jar:$KT/kotlinx-coroutines-core-jvm-1.8.0.jar:$KT/annotations-13.0.jar
mkdir -p $OUT/signin
java -Xmx2g -cp $KCP org.jetbrains.kotlin.cli.jvm.K2JVMCompiler -no-stdlib -no-reflect -jvm-target 17 -no-jdk \
  -cp $KT/kotlin-stdlib-2.4.0.jar:${ANDROID_JAR:?set ANDROID_JAR}:${WEBKIT_JAR:?set WEBKIT_JAR}:$OUT/main \
  -d $OUT/signin $ROOT/android/app/src/debug/kotlin/com/chakcaad/aethone/fox/signin/*.kt
echo SIGNIN_COMPILE_OK
