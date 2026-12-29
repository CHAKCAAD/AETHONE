#!/usr/bin/env bash
# M4.5 (F7) — build ONLY zeptun's JNI bridge for the fox-harness emulator job.
#
# The fox-emulator APKs carried no zeptun (the job does not depend on the
# native-cores matrix, which an abi=arm64-v8a round collapses to arm64 only),
# so the Fox TUN could not run on the x86_64 emulator. This is the zeptun
# stage of scripts/build_native.sh, verbatim in substance and at the SAME
# frozen pins (ZEPTUN_SHA, zeptun-hybrid-routing.patch, Zig 0.16.0, NDK r26d,
# ABIS scoping, intermediates outside the output), for one ABI, without
# building Aether / lyrebird / psiphon. build_native.sh itself is unchanged.
#
#   scripts/fox-emu-zeptun.sh <abi> <src-cache> <out-dir>
# Env: ZIG, ANDROID_NDK_HOME, ZEPTUN_REPO, ZEPTUN_SHA (the workflow's pins).
set -euo pipefail
ABI="${1:?abi}"; SRC_CACHE="${2:?src-cache}"; OUT="${3:?out}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
: "${ZEPTUN_REPO:?}"; : "${ZEPTUN_SHA:?}"; : "${ZIG:?}"; : "${ANDROID_NDK_HOME:?}"
die() { echo "FATAL: $*" >&2; exit 1; }
mkdir -p "$SRC_CACHE" "$OUT"
ZEPTUN_SRC="$SRC_CACHE/zeptun"
if [ ! -d "$ZEPTUN_SRC/.git" ]; then git clone --filter=blob:none "$ZEPTUN_REPO" "$ZEPTUN_SRC"; fi
git -C "$ZEPTUN_SRC" checkout -q "$ZEPTUN_SHA"
[ "$(git -C "$ZEPTUN_SRC" rev-parse HEAD)" = "$ZEPTUN_SHA" ] || die "zeptun pin mismatch"
PATCH="$SCRIPT_DIR/zeptun-hybrid-routing.patch"
git -C "$ZEPTUN_SRC" checkout -- .
git -C "$ZEPTUN_SRC" clean -fdq -e zig-out
git -C "$ZEPTUN_SRC" apply --whitespace=nowarn "$PATCH" || die "zeptun routing patch does not apply"
rm -rf "$ZEPTUN_SRC/zig-out"
ZBUILD="$SRC_CACHE/zeptun-build.tmp"
rm -rf "$ZBUILD"
( cd "$ZEPTUN_SRC"; export ZIG ANDROID_NDK_HOME ABIS="$ABI" OUT="$ZBUILD"; sh scripts/build_android.sh )
JNI="$ZBUILD/jniLibs/$ABI/libzeptun-jni.so"
[ -f "$JNI" ] || die "missing $JNI"
cp "$JNI" "$OUT/libzeptun-jni.so"
rm -rf "$ZBUILD"
echo "zeptun $ABI @ ${ZEPTUN_SHA:0:12} + patch $(sha256sum "$PATCH" | cut -c1-16): $(sha256sum "$OUT/libzeptun-jni.so" | cut -c1-64)"
