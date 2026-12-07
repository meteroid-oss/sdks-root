#!/usr/bin/env bash
# Starts a fresh stack (compose.yml), waits until it serves, and prints what the scenarios need, as
# lines for $GITHUB_ENV or `export`:
#
#   METEROID_BASE_URL, METEROID_API_KEY        for run.sh (Respect)
#   METEROID_TEST_BASE_URL, METEROID_TEST_API_KEY, METEROID_TEST_INPUT_*
#                                              for the SDK tests perseid generates
#
#   TEST_CLOCK_ENABLED=true LICENSE_ACTIVATION_CODE=… scenarios/stack/up.sh >> "$GITHUB_ENV"
#
# Any stack of this project is removed first, with its data. `docker compose -p meteroid-scenarios
# down -v` removes it after. Logs: `docker compose -p meteroid-scenarios logs`.
set -euo pipefail
# GNU date (Linux, CI); on macOS install coreutils and put its gnubin first in PATH.

here="$(cd "$(dirname "$0")" && pwd)"
compose=(docker compose -f "$here/compose.yml")
port="${METEROID_PORT:-8084}"
base="http://localhost:$port"
# An empty code (a workflow without the secret) would be redeemed, and refused: pass none.
[ -n "${LICENSE_ACTIVATION_CODE:-}" ] || unset LICENSE_ACTIVATION_CODE

fail() {
  echo "::error::$1" >&2
  "${compose[@]}" ps -a >&2
  "${compose[@]}" logs --tail 60 meteroid-api meteroid-worker metering-api >&2
  exit 1
}

"${compose[@]}" down -v --remove-orphans >&2 2>/dev/null || true
key="$("${compose[@]}" config --format json | jq -r '.services["meteroid-api"].environment.INSTANCE_BOOTSTRAP_API_KEY')"
me() { curl -fsS "$base/api/v2/me" -H "Authorization: Bearer $key" 2>/dev/null; }

# The registries rate-limit per minute, and CI starts 14 of these at once: pull with backoff.
for attempt in 1 2 3 4 5 6; do
  "${compose[@]}" pull --quiet >&2 && break
  [ "$attempt" = 6 ] && fail "could not pull the images"
  echo "pull failed (attempt $attempt), retrying in $((attempt * 20)) s" >&2
  sleep $((attempt * 20))
done
"${compose[@]}" up -d --quiet-pull >&2

# The API installs the key once migrated and bootstrapped, before it listens.
for _ in $(seq 300); do me >/dev/null && break; sleep 2; done
me >/dev/null || fail "the API doesn't answer $base/api/v2/me with the bootstrap key in 10 minutes"

# The worker redeems a license code in the background, against LICENSE_SERVER_URL, and every
# process picks it up within seconds: wait until the API reports it on /api/v2/me.
if [ -n "${LICENSE_ACTIVATION_CODE:-}" ]; then
  condition=
  for _ in $(seq 90); do
    condition="$(me | jq -r '.instance.license.condition // ""' 2>/dev/null || true)"
    [ "$condition" = licensed ] && break
    sleep 2
  done
  if [ "$condition" = licensed ]; then
    echo "license: licensed" >&2
  else
    # Why, as the worker that redeems the code logged it.
    why="$("${compose[@]}" logs --no-color meteroid-worker 2>&1 \
      | grep -oE 'LICENSE_ACTIVATION_CODE (was not accepted|could not be redeemed yet).*' | tail -1 || true)"
    outcome="the API's license is ${condition:-unknown} after 3 minutes${why:+: $why}"
    # The clock needs the license; the other workflows run unlicensed (the `-licensed` ones fail).
    if [ "${TEST_CLOCK_ENABLED:-false}" = true ]; then fail "$outcome"; else echo "::warning::$outcome" >&2; fi
  fi
fi

# Metering creates its ClickHouse tables on start; usage reads fail until it serves.
healthy() { [ "$(docker inspect -f '{{.State.Health.Status}}' "$("${compose[@]}" ps -q metering-api)" 2>/dev/null)" = healthy ]; }
for _ in $(seq 150); do healthy && break; sleep 2; done
healthy || fail "metering-api isn't healthy"
[ "$("${compose[@]}" ps --format '{{.State}}' meteroid-worker)" = running ] || fail "meteroid-worker isn't running"

if [ "${TEST_CLOCK_ENABLED:-false}" = true ]; then
  clock="$(curl -sS -w '\n%{http_code}' "$base/api/v2/test_clock" -H "Authorization: Bearer $key")"
  [ "${clock##*$'\n'}" = 200 ] || fail "GET /api/v2/test_clock answered ${clock##*$'\n'}: ${clock%$'\n'*}"
  echo "test clock: ${clock%$'\n'*}" >&2
fi

month="$(date -u +%Y-%m-01)"
cat <<EOF
METEROID_BASE_URL=$base
METEROID_API_KEY=$key
METEROID_TEST_BASE_URL=$base
METEROID_TEST_API_KEY=$key
METEROID_TEST_INPUT_API_KEY=$key
METEROID_TEST_INPUT_TODAY=$(date -u +%F)
METEROID_TEST_INPUT_TOMORROW=$(date -u -d tomorrow +%F)
METEROID_TEST_INPUT_MONTHS_AGO_1=$(date -u -d "$month -1 month" +%F)
METEROID_TEST_INPUT_MONTHS_AGO_2=$(date -u -d "$month -2 months" +%F)
EOF
