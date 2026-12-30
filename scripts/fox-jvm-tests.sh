#!/bin/bash
# Standalone Kotlin JVM test runner for the Fox package, for machines without Gradle.
# Compiles with -no-jdk against android.jar so it matches Gradle's Android unit-test
# classpath (JDK-only APIs such as com.sun.* fail here exactly as they fail in CI).
# Needs: KT_DIR with Kotlin 2.4.0 compiler jars + JUnit 4.13.2 + hamcrest 1.3 (Maven Central),
#        ANDROID_JAR = platforms/android-36/android.jar.
# Optional: FOX_POCBUNDLE (signed PoC bundle dir), FOX_DIST (core dist dir), COMPILE_ONLY=1.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
KT=${KT_DIR:?set KT_DIR}; A=$ROOT/android/app/src
OUT=${OUT_DIR:-$(mktemp -d)}; rm -rf $OUT; mkdir -p $OUT/main $OUT/test
KCP=$KT/kotlin-compiler-embeddable-2.4.0.jar:$KT/kotlin-stdlib-2.4.0.jar:$KT/kotlin-script-runtime-2.4.0.jar:$KT/kotlin-reflect-2.4.0.jar:$KT/kotlin-daemon-embeddable-2.4.0.jar:$KT/trove4j-1.0.20200330.jar:$KT/kotlinx-coroutines-core-jvm-1.8.0.jar:$KT/annotations-13.0.jar
ANDROID=${ANDROID_JAR:?set ANDROID_JAR}
kc() { java -Xmx2g -cp $KCP org.jetbrains.kotlin.cli.jvm.K2JVMCompiler -no-stdlib -no-reflect -jvm-target 17 -no-jdk "$@"; }
MAIN="$A/main/kotlin/com/chakcaad/aethone/fox/*.kt $A/main/kotlin/com/chakcaad/aethone/fox/vault/*.kt $A/main/kotlin/com/chakcaad/aethone/shield/MiniJson.kt $A/main/kotlin/com/chakcaad/aethone/shield/SocksAuth.kt $A/main/kotlin/com/chakcaad/aethone/shield/LoopbackSession.kt $A/debug/kotlin/com/chakcaad/aethone/fox/*.kt $A/${FOX_CORE_PIN_DIR:-foxcore-release}/kotlin/com/chakcaad/aethone/fox/*.kt"
echo "== compile main (fox + fox/vault + MiniJson + SocksAuth + LoopbackSession + debug PoC) against $ANDROID"
kc -cp $KT/kotlin-stdlib-2.4.0.jar:$ANDROID -d $OUT/main $MAIN
[ "$COMPILE_ONLY" = 1 ] && { echo COMPILE_OK; exit 0; }
echo "== compile tests"
kc -Xfriend-paths=$OUT/main -cp $KT/kotlin-stdlib-2.4.0.jar:$ANDROID:$OUT/main:$KT/junit-4.13.2.jar -d $OUT/test $A/test/kotlin/com/chakcaad/aethone/fox/*.kt $A/test/kotlin/com/chakcaad/aethone/fox/vault/*.kt
cp -r $A/test/resources/* $OUT/test/ 2>/dev/null || true
CLASSES=$(cd $OUT/test && find . -name '*Test.class' | sed 's#^\./##; s#\.class$##; s#/#.#g' | sort)
echo "== run: $CLASSES"
java -Djava.io.tmpdir=${TEST_TMP:-/tmp} -Dfox.pocbundle=${FOX_POCBUNDLE:-} -Dfox.dist=${FOX_DIST:-} \
  -cp $OUT/test:$OUT/main:$KT/kotlin-stdlib-2.4.0.jar:$KT/junit-4.13.2.jar:$KT/hamcrest-core-1.3.jar org.junit.runner.JUnitCore $CLASSES
