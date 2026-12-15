#!/usr/bin/env bash
# CI resilience against Maven Central / Gradle Plugin Portal rate limiting
# (HTTP 429), added in the Phase 1.2 × IAPE finalization after three runs in
# a row died on dependency DOWNLOADS — never on a test (Debug APK
# 49565893404 attempts 1 and 2; earlier c7fdb767 attempt 1).
#
# Two modes, both limited to NETWORK dependency-resolution errors:
#
#   ci_gradle_resilience.sh prefetch
#       From android/: resolves the build-script classpath and the app's
#       debug runtime + debug unit-test runtime classpaths (incl. Robolectric
#       and its nativeruntime-dist-compat) into the Gradle cache, with a
#       bounded back-off retry. It compiles nothing and runs no test. It
#       never fails the job: if the network stays rate-limited it warns and
#       returns 0 — the REAL build and test steps that follow still run in
#       full and decide the job's result.
#
#   ci_gradle_resilience.sh run -- <command…>
#       Runs <command> once; repeats it (max 3 attempts, 60 s / 120 s back-off)
#       ONLY when it failed AND its log shows a dependency-download network
#       error (429, timeouts, resets, "Could not GET/HEAD") AND the log shows
#       no test result at all (no executed/failed tests). A compile error, a
#       failing or skipped test, or any other failure is returned at once,
#       unchanged — nothing is skipped, made optional or weakened.
set -uo pipefail

NET_RE='status code 429|HTTP 429|429 Too Many Requests|Too Many Requests|Read timed out|connect timed out|Connection reset|Remote host terminated the handshake|Could not GET '\''?https?://|Could not HEAD '\''?https?://'
# Any sign that tests ran (or failed) — such a failure is never retried.
TEST_RE='There were failing tests|tests completed|> Task :app:test[A-Za-z]*UnitTest FAILED|AssertionError|Test[A-Za-z0-9_$]* > .* FAILED'

is_network_only() { # $1 = log file
  grep -Eq "$NET_RE" "$1" && ! grep -Eq "$TEST_RE" "$1"
}

mode="${1:-}"; shift || true
case "$mode" in
  prefetch)
    cd android || { echo "::warning::prefetch: no android/ dir"; exit 0; }
    log=$(mktemp)
    for attempt in 1 2 3 4; do
      : > "$log"
      # `dependencies` renders unresolvable entries as FAILED instead of
      # failing, so the log decides; buildEnvironment resolves the plugins.
      ./gradlew --no-daemon buildEnvironment \
        :app:dependencies --configuration debugRuntimeClasspath >>"$log" 2>&1
      rc1=$?
      ./gradlew --no-daemon :app:dependencies \
        --configuration debugUnitTestRuntimeClasspath >>"$log" 2>&1
      rc2=$?
      if [ $rc1 -eq 0 ] && [ $rc2 -eq 0 ] && ! grep -Eq ' FAILED$|Could not resolve' "$log"; then
        echo "gradle prefetch: dependencies resolved (attempt $attempt)"
        exit 0
      fi
      if ! grep -Eq "$NET_RE" "$log"; then
        echo "::warning::gradle prefetch failed without a network error (attempt $attempt) — the build/test steps decide:"
        tail -n 40 "$log"
        exit 0
      fi
      grep -Eo "$NET_RE" "$log" | sort | uniq -c | head -5
      [ $attempt -lt 4 ] || break
      wait_s=$((attempt * 45))
      echo "::warning::gradle prefetch: network/rate-limit error (infra), retry $((attempt + 1))/4 in ${wait_s}s"
      sleep "$wait_s"
    done
    echo "::warning::gradle prefetch: still rate-limited after 4 attempts (INFRA, not code) — continuing; the build/test steps run unchanged"
    tail -n 40 "$log"
    exit 0
    ;;
  run)
    [ "${1:-}" = "--" ] && shift
    [ $# -gt 0 ] || { echo "usage: $0 run -- <command…>"; exit 2; }
    log=$(mktemp)
    for attempt in 1 2 3; do
      "$@" 2>&1 | tee "$log"
      rc=${PIPESTATUS[0]}
      [ "$rc" -eq 0 ] && exit 0
      if ! is_network_only "$log"; then
        exit "$rc" # a real failure (compile, test, anything else): as is
      fi
      [ $attempt -lt 3 ] || break
      wait_s=$((attempt * 60))
      echo "::warning::dependency download hit a network/rate-limit error (INFRA, no test ran); attempt $((attempt + 1))/3 in ${wait_s}s"
      sleep "$wait_s"
    done
    echo "::error::dependency download still failing after 3 attempts — INFRA (network / HTTP 429), not a code or test failure"
    exit "$rc"
    ;;
  *)
    echo "usage: $0 prefetch | run -- <command…>"; exit 2 ;;
esac
