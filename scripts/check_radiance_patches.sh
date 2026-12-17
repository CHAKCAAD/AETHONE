#!/usr/bin/env bash
# v1.2 guard — the Radiance patches AETHONE ships apply, IN ORDER, to the
# pinned Radiance module (native/lanternbridge/go.mod) and are in effect:
#
#   1. scripts/radiance-socks-auth.patch      (Family Shield 2.1 inbound auth)
#   2. scripts/radiance-upstream-chain.patch  («Lantern over WARP» detour)
#
# build_lantern.sh / build_lantern_windows.sh apply the same two files the
# same way; this script lets CI (and a developer) fail fast — before the
# NDK/mingw build — when a Radiance pin bump or a patch edit breaks either.
#
#   bash scripts/check_radiance_patches.sh            # apply + marker checks
#   bash scripts/check_radiance_patches.sh --test     # + go test ./vpn -run TestAethoneChain
#
# RAD_SRC=<dir> overrides the module directory (an already-downloaded
# pristine copy of the pin); otherwise `go mod download` + `go list -m`
# resolve it from the lanternbridge module.
set -euo pipefail

die() { echo "FATAL: $*" >&2; exit 1; }

RUN_TESTS=0
[ "${1:-}" = "--test" ] && RUN_TESTS=1

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AUTH_PATCH="$ROOT/scripts/radiance-socks-auth.patch"
CHAIN_PATCH="$ROOT/scripts/radiance-upstream-chain.patch"
[ -f "$AUTH_PATCH" ] || die "missing $AUTH_PATCH"
[ -f "$CHAIN_PATCH" ] || die "missing $CHAIN_PATCH"

if [ -z "${RAD_SRC:-}" ]; then
  cd "$ROOT/native/lanternbridge"
  go mod download github.com/getlantern/radiance
  RAD_SRC="$(go list -m -f '{{.Dir}}' github.com/getlantern/radiance)"
fi
[ -d "$RAD_SRC/vpn" ] || die "radiance module dir not found: $RAD_SRC"

# `patch` (CI, the build scripts) or, where it is absent, `git apply` — the
# same -p1 unified diffs, strict (no fuzz) in both.
apply_patch() { # <dir> <patch> [--dry-run]
  if command -v patch >/dev/null 2>&1; then
    patch -p1 --forward -F0 -s ${3:-} -d "$1" < "$2" >/dev/null
  else
    (cd "$1" && git apply -p1 ${3:+--check} "$2")
  fi
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cp -r "$RAD_SRC" "$WORK/radiance"
chmod -R u+w "$WORK/radiance"

apply_patch "$WORK/radiance" "$AUTH_PATCH" --dry-run \
  || die "radiance-socks-auth.patch does not apply to the pinned Radiance"
apply_patch "$WORK/radiance" "$AUTH_PATCH"
grep -q 'AETHONE_SOCKS_PASSWORD' "$WORK/radiance/vpn/boxoptions_novpn.go" \
  || die "radiance-socks-auth.patch not in effect"

apply_patch "$WORK/radiance" "$CHAIN_PATCH" --dry-run \
  || die "radiance-upstream-chain.patch does not apply on top of the socks-auth patch"
apply_patch "$WORK/radiance" "$CHAIN_PATCH"
grep -q 'aethoneChainOptions(&opts)' "$WORK/radiance/vpn/boxoptions.go" \
  || die "upstream-chain hook missing in vpn/boxoptions.go"
grep -q 'aethoneChainServers(list)' "$WORK/radiance/vpn/hostaccess.go" \
  || die "upstream-chain hook missing in vpn/hostaccess.go"
grep -q 'aethoneChainStandalone(outbounds)' "$WORK/radiance/vpn/vpn.go" \
  || die "upstream-chain hook missing in vpn/vpn.go"
[ -f "$WORK/radiance/vpn/aethone_upstream.go" ] || die "vpn/aethone_upstream.go missing"

# No leftovers: a fuzzy/offset apply would leave .orig/.rej files.
if find "$WORK/radiance" -name '*.rej' | grep -q .; then die "patch rejects present"; fi

echo "[radiance] both patches apply cleanly and are in effect" \
  "(auth $(sha256sum "$AUTH_PATCH" | cut -c1-16), chain $(sha256sum "$CHAIN_PATCH" | cut -c1-16))"

if [ "$RUN_TESTS" = 1 ]; then
  (cd "$WORK/radiance" && go test -tags=novpn -count=1 -run 'TestAethoneChain' ./vpn)
fi
