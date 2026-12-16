#!/usr/bin/env bash
# Pre-fetch the Robolectric android-all-instrumented runtime jars into the
# local Maven repository BEFORE the JVM unit tests run.
#
# Why: Robolectric downloads these jars itself, at TEST RUNTIME, outside
# Gradle's dependency cache (so setup-java `cache: gradle` and
# ci_gradle_resilience.sh never see them). On a cold runner every Robolectric
# test class then hits Maven Central mid-run, and HTTP 429 fails those tests
# (Debug APK run 49809533281, job 153513973031: 69/354 failed, all 429 for
# android-all-instrumented-15-robolectric-12650502-i7.jar).
#
# Where: Robolectric 4.14.1's MavenDependencyResolver uses the local repo
# ~/.m2/repository (no maven.repo.local / robolectric.dependency.* override
# in this project) and treats a jar that already exists there as fetched
# (MavenArtifactFetcher: "if the file exists in the local repository, it has
# been fetched successfully"). This script lays out exactly the same files
# (jar, jar.sha512, pom, pom.sha512) after verifying the SHA-512, so the
# tests find them locally. The workflow caches that directory with
# actions/cache, keyed on this file + the Gradle file pinning Robolectric.
#
# Versions: DefaultSdkProvider @ robolectric-4.14.1, PREINSTRUMENTED_VERSION=7,
# for the SDKs the suites use: @Config(sdk=[25]), @Config(sdk=[34]) and the
# default (max known SDK 35). Update this list together with the Robolectric
# version in android/app/build.gradle.kts.
#
# It only downloads. It runs no test and never fails the job: if Maven
# Central stays rate-limited it warns and returns 0, and the test step runs
# in full and decides (Robolectric then fetches whatever is still missing).
set -uo pipefail

REPO_URL="${ROBOLECTRIC_REPO_URL:-https://repo1.maven.org/maven2}"
LOCAL_REPO="${HOME}/.m2/repository"
GROUP_PATH="org/robolectric/android-all-instrumented"
VERSIONS=(
  "7.1.0_r7-robolectric-r1-i7"   # SDK 25
  "14-robolectric-10818077-i7"   # SDK 34
  "15-robolectric-12650502-i7"   # SDK 35 (default / max for 4.14.1)
)

# curl with back-off; --retry covers 429/5xx/timeouts (honours Retry-After).
fetch() { # $1 url, $2 out
  curl -fsSL --retry 6 --retry-delay 20 --retry-max-time 600 \
    --retry-all-errors --connect-timeout 30 -o "$2" "$1"
}

ok=0; bad=0
for v in "${VERSIONS[@]}"; do
  dir="$LOCAL_REPO/$GROUP_PATH/$v"
  base="android-all-instrumented-$v"
  if [ -s "$dir/$base.jar" ] && [ -s "$dir/$base.pom" ]; then
    echo "robolectric jar present (cache): $base.jar ($(stat -c %s "$dir/$base.jar") bytes)"
    ok=$((ok+1)); continue
  fi
  tmp=$(mktemp -d)
  good=1
  for ext in pom jar; do
    f="$base.$ext"
    if ! fetch "$REPO_URL/$GROUP_PATH/$v/$f.sha512" "$tmp/$f.sha512" \
       || ! fetch "$REPO_URL/$GROUP_PATH/$v/$f" "$tmp/$f"; then
      echo "::warning::robolectric prefetch: download failed for $f"; good=0; break
    fi
    want=$(awk '{print tolower($1); exit}' "$tmp/$f.sha512")
    got=$(sha512sum "$tmp/$f" | awk '{print $1}')
    if [ "$want" != "$got" ]; then
      echo "::warning::robolectric prefetch: SHA-512 mismatch for $f — discarded"; good=0; break
    fi
  done
  if [ $good -eq 1 ]; then
    mkdir -p "$dir"
    # jar last, so a present jar always means a complete, verified set.
    for f in "$base.pom.sha512" "$base.pom" "$base.jar.sha512" "$base.jar"; do mv "$tmp/$f" "$dir/$f"; done
    echo "robolectric jar fetched + SHA-512 verified: $base.jar ($(stat -c %s "$dir/$base.jar") bytes)"
    ok=$((ok+1))
  else
    bad=$((bad+1))
  fi
  rm -rf "$tmp"
done

echo "robolectric prefetch: $ok/${#VERSIONS[@]} jars ready in $LOCAL_REPO/$GROUP_PATH ($bad missing)"
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  [ $bad -eq 0 ] && echo "complete=true" >> "$GITHUB_OUTPUT" || echo "complete=false" >> "$GITHUB_OUTPUT"
fi
exit 0
