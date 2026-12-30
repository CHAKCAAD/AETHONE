#!/bin/bash
# M4.6.2 HOST MOCK END-TO-END runner: Kotlin -> JNI -> new core -> loopback fake Mozilla.
# Evidence type "mock E2E (host JVM)" — NOT Android/emulator/device/Mozilla.
#
# Needs (all local, nothing reaches the internet):
#   FOX_E2E_HOSTLIB  host build of libfoxcore (go build -tags foxjni,foxharness -buildmode=c-shared,
#                    -X main.harnessCP=127.0.0.1:18443 -X main.harnessCA=<run CA>) of the pinned
#                    dev-api2 source commit, version stamp = the dev pin's version
#   FOX_E2E_FAKE     cmd/fakemozilla binary;  FOX_E2E_CERTS  its -gen directory (leaf.pem/leaf.key)
#   KT_DIR / ANDROID_JAR as scripts/fox-jvm-tests.sh;  OUT_DIR scratch
# Compiles the Fox main sources WITH THE DEV-API2 FoxCoreBuildPin (src/foxcore-dev-api2/kotlin),
# exactly like `-PfoxCoreChannel=dev-api2` does for the debug build type.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
A=$ROOT/android/app/src
KT=${KT_DIR:?}; ANDROID=${ANDROID_JAR:?}; OUT=${OUT_DIR:?}
: "${FOX_E2E_HOSTLIB:?}" "${FOX_E2E_FAKE:?}" "${FOX_E2E_CERTS:?}"
rm -rf "$OUT"; mkdir -p "$OUT/main" "$OUT/test" "$OUT/tmp"
KCP=$KT/kotlin-compiler-embeddable-2.4.0.jar:$KT/kotlin-stdlib-2.4.0.jar:$KT/kotlin-script-runtime-2.4.0.jar:$KT/kotlin-reflect-2.4.0.jar:$KT/kotlin-daemon-embeddable-2.4.0.jar:$KT/trove4j-1.0.20200330.jar:$KT/kotlinx-coroutines-core-jvm-1.8.0.jar:$KT/annotations-13.0.jar
kc() { java -Xmx2g -cp $KCP org.jetbrains.kotlin.cli.jvm.K2JVMCompiler -no-stdlib -no-reflect -jvm-target 17 -no-jdk "$@"; }
echo "== compile main with the dev-api2 FoxCoreBuildPin"
kc -cp $KT/kotlin-stdlib-2.4.0.jar:$ANDROID -d $OUT/main $A/main/kotlin/com/chakcaad/aethone/fox/*.kt $A/main/kotlin/com/chakcaad/aethone/fox/vault/*.kt \
  $A/main/kotlin/com/chakcaad/aethone/shield/MiniJson.kt $A/main/kotlin/com/chakcaad/aethone/shield/SocksAuth.kt $A/main/kotlin/com/chakcaad/aethone/shield/LoopbackSession.kt \
  $A/debug/kotlin/com/chakcaad/aethone/fox/*.kt $A/foxcore-dev-api2/kotlin/com/chakcaad/aethone/fox/*.kt
echo "== compile e2e"
kc -Xfriend-paths=$OUT/main -cp $KT/kotlin-stdlib-2.4.0.jar:$ANDROID:$OUT/main:$KT/junit-4.13.2.jar -d $OUT/test \
  $A/test/kotlin/com/chakcaad/aethone/fox/vault/VaultTestSupport.kt $A/test/kotlin/com/chakcaad/aethone/fox/e2e/*.kt
CP=$OUT/test:$OUT/main:$KT/kotlin-stdlib-2.4.0.jar:$KT/junit-4.13.2.jar:$KT/hamcrest-core-1.3.jar
echo "== fakemozilla (loopback only)"
"$FOX_E2E_FAKE" -certs "$FOX_E2E_CERTS" -cp 127.0.0.1:18443 -proxy 127.0.0.1:18444 -ctl 127.0.0.1:18445 > "$OUT/fake.log" 2>&1 &
FAKE=$!
trap 'kill $FAKE 2>/dev/null || true' EXIT
for i in $(seq 1 50); do curl -fs http://127.0.0.1:18445/health >/dev/null 2>&1 && break; sleep 0.2; done
curl -fs http://127.0.0.1:18445/health
echo
echo "== run (child log: $OUT/child.log)"
set +e
java -Djava.io.tmpdir=$OUT/tmp -Dfox.e2e.hostlib="$FOX_E2E_HOSTLIB" -Dfox.e2e.ctl=127.0.0.1:18445 -Dfox.e2e.proxy=127.0.0.1:18444 \
  -Dfox.e2e.childlog=$OUT/child.log -cp $CP org.junit.runner.JUnitCore ${FOX_E2E_TESTS:-com.chakcaad.aethone.fox.e2e.FoxApi2HostE2ETest}
rc=$?
set -e
curl -fs http://127.0.0.1:18445/state > "$OUT/fake-state-final.json" || true
exit $rc
