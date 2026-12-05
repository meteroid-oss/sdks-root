#!/usr/bin/env bash
# Runs the workflow tests perseid generated into one SDK (`workflows` in perseid.toml) against a
# live Meteroid, with the env `stack/up.sh` prints exported:
#
#   scenarios/sdk-test.sh <language> [main|clock] [sdk directory, default out/<language>]
#
# `main` runs every workflow but the `clock-…` ones; `clock` runs only those, on an instance with
# the test clock. They need separate instances: the clock only moves forward, and once it has
# moved, the workflows that take today's date expect other invoices.
#
# Toolchains: Node 22, Python 3.10+, Go, Rust, Java 11+ with Gradle, .NET 8.
set -euo pipefail

lang="${1:?usage: sdk-test.sh <rust|typescript|python|go|java|csharp> [main|clock] [dir]}"
pass="${2:-main}"
dir="${3:-out/$lang}"
case "$pass" in main | clock) ;; *) echo "pass: main or clock, not $pass" >&2; exit 2 ;; esac
: "${METEROID_TEST_BASE_URL:?export the env scenarios/stack/up.sh prints}"
: "${METEROID_TEST_API_KEY:?export the env scenarios/stack/up.sh prints}"

here="$(cd "$(dirname "$0")" && pwd)"
cd "$dir"
clock() { [ "$pass" = clock ]; }

case "$lang" in
  typescript)
    npm install --no-audit --no-fund
    # `npm test` compiles the tests to dist-test/ and runs `node --test` there.
    if clock; then filter=--test-name-pattern=^clock-; else filter=--test-skip-pattern=^clock-; fi
    npm test -- "$filter" tests/api/workflows.arazzo.test.js
    ;;
  python)
    python3 -m pip install -q -e '.[dev]'
    if clock; then filter=clock; else filter="not clock"; fi
    python3 -m pytest tests/test_arazzo_workflows.py -k "$filter" -v
    ;;
  go)
    # `go test` stops a binary after 10 minutes by default.
    if clock; then
      go test -count=1 -timeout 3h -v -run '^TestArazzo_Clock' .
    else
      go test -count=1 -timeout 3h -v -run '^TestArazzo_' -skip '^TestArazzo_Clock' .
    fi
    ;;
  rust)
    if clock; then
      cargo test --test arazzo_workflows -- clock_
    else
      cargo test --test arazzo_workflows -- --skip clock_
    fi
    ;;
  java)
    # Gradle's --tests only includes: the exclusion and full failure output come from an init script.
    init="$(mktemp --suffix=.gradle)"
    cat > "$init" <<EOF
allprojects {
  tasks.withType(Test).configureEach {
    filter {
      $(if clock; then echo "includeTestsMatching '*ArazzoWorkflowsTest.clock*'"; else echo "includeTestsMatching '*ArazzoWorkflowsTest'; excludeTestsMatching '*ArazzoWorkflowsTest.clock*'"; fi)
    }
    testLogging { events 'passed', 'skipped', 'failed'; exceptionFormat 'full' }
  }
}
EOF
    # Plugins first, retried: both repositories have failed to serve one on some runners for a few
    # minutes. Once resolved, they are in Gradle's cache; the tests themselves run once.
    for attempt in 1 2 3; do
      gradle --no-daemon --quiet --init-script "$here/gradle-plugins.init.gradle" help && break
      [ "$attempt" = 3 ] && exit 1
      echo "::warning::Gradle could not resolve its plugins (attempt $attempt); retrying in 30s" >&2
      sleep 30
    done
    gradle --no-daemon --stacktrace --init-script "$here/gradle-plugins.init.gradle" --init-script "$init" test
    ;;
  csharp)
    if clock; then
      filter='FullyQualifiedName~ArazzoWorkflowsTests.Clock'
    else
      filter='FullyQualifiedName~ArazzoWorkflowsTests&FullyQualifiedName!~ArazzoWorkflowsTests.Clock'
    fi
    dotnet test --filter "$filter" --logger 'console;verbosity=normal'
    ;;
  *) echo "unknown language: $lang" >&2; exit 2 ;;
esac
