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
# (jar, jar.sha512, pom, pom.sha512) after checking a PINNED SHA-512, so the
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

# Maven Central first, then Google's official Maven Central mirror (same
# artifacts, different rate limiter). Files are accepted ONLY when they match
# the SHA-512 pinned below (taken from repo1.maven.org on 2026-12-16), so a
# mirror can never inject a different jar.
MIRRORS=(
  "${ROBOLECTRIC_REPO_URL:-https://repo1.maven.org/maven2}"
  "https://maven-central.storage-download.googleapis.com/maven2"
)
LOCAL_REPO="${HOME}/.m2/repository"
GROUP_PATH="org/robolectric/android-all-instrumented"
# version | jar SHA-512 | pom SHA-512
ARTIFACTS=(
  "7.1.0_r7-robolectric-r1-i7|3abd7f424180c3881b6c909582a8db52999d320e55bda767f5b0f08b7617ed038084d61a77a012285357920e21a47859e93f7158485a8fc812165b670a24fa29|85701fa77f65f48a04cd4e62e8ba9aa20235d262336b85c07d70197c8d287f6ad140d29bbe497e766abb00e869f0e5cef7c1a48bd41269470d0da7fb6a8030c0"   # SDK 25
  "14-robolectric-10818077-i7|7cdc0b1306e7865f1acd25a363073149654caee5b8e278c5ae37ff4724185724eff39f0b0111800b521e640bb28698d9d2e655134a801569a0f07470e7b5f455|fb97a3028bb1eb4c4b3d1ab9c23c8b6b245842139f76194afc16afe002a212c2f93baff400a83cb6f35e525d0753e5b13aeda172fbdf0f628b25d21aa4a065d6"   # SDK 34
  "15-robolectric-12650502-i7|87bdd0341838f5f630e1ff412ab29cb2f06e0f8cb7751f14679d11b4ee6084873001f8f6a8581ae6e139fa7c9a654b632412827430f984ebecc3c2588674f7e7|2fd37e590a1cc4e661975041a53a307f27e01aa56a4f391325d6644a435d46ce194f1ee9f8acaf8dfd164f8a9fe9b86fe2a0045b515964a3e8d7f02042732c3c"   # SDK 35 (default / max for 4.14.1)
)

# curl with a bounded back-off per mirror; --retry covers 429/5xx/timeouts
# (honours Retry-After). Prints the HTTP failure so 429s are visible.
fetch() { # $1 url, $2 out
  curl -fsSL --retry 4 --retry-delay 15 --retry-max-time 180 \
    --retry-all-errors --connect-timeout 30 -o "$2" "$1"
}

# get <relpath> <sha512> <out>: first mirror whose file matches the pin wins.
get() {
  local m
  for m in "${MIRRORS[@]}"; do
    if fetch "$m/$1" "$3" && [ -s "$3" ]; then
      if [ "$(sha512sum "$3" | awk '{print $1}')" = "$2" ]; then
        echo "  ok  $1  <- $m"; return 0
      fi
      echo "::warning::robolectric prefetch: SHA-512 mismatch for $1 from $m — discarded"
    else
      echo "::warning::robolectric prefetch: $1 not fetched from $m (rate limit / network)"
    fi
    rm -f "$3"
  done
  return 1
}

ok=0; bad=0
for a in "${ARTIFACTS[@]}"; do
  IFS='|' read -r v jar_sha pom_sha <<<"$a"
  dir="$LOCAL_REPO/$GROUP_PATH/$v"
  base="android-all-instrumented-$v"
  if [ -s "$dir/$base.jar" ] && [ "$(sha512sum "$dir/$base.jar" | awk '{print $1}')" = "$jar_sha" ]; then
    echo "robolectric jar present + SHA-512 matches pin: $base.jar"
    ok=$((ok+1)); continue
  fi
  tmp=$(mktemp -d)
  if get "$GROUP_PATH/$v/$base.pom" "$pom_sha" "$tmp/$base.pom" \
     && get "$GROUP_PATH/$v/$base.jar" "$jar_sha" "$tmp/$base.jar"; then
    # The .sha512 side files Robolectric's own fetcher would write.
    printf '%s' "$pom_sha" > "$tmp/$base.pom.sha512"
    printf '%s' "$jar_sha" > "$tmp/$base.jar.sha512"
    mkdir -p "$dir"
    # jar last, so a present jar always means a complete, verified set.
    for f in "$base.pom.sha512" "$base.pom" "$base.jar.sha512" "$base.jar"; do mv "$tmp/$f" "$dir/$f"; done
    echo "robolectric jar ready: $base.jar ($(stat -c %s "$dir/$base.jar") bytes)"
    ok=$((ok+1))
  else
    bad=$((bad+1))
  fi
  rm -rf "$tmp"
done

echo "robolectric prefetch: $ok/${#ARTIFACTS[@]} jars ready in $LOCAL_REPO/$GROUP_PATH ($bad missing)"
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  [ $bad -eq 0 ] && echo "complete=true" >> "$GITHUB_OUTPUT" || echo "complete=false" >> "$GITHUB_OUTPUT"
fi
exit 0
