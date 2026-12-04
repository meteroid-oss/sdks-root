#!/usr/bin/env bash
# Starts a fresh stack (compose.yml) and prints what the scenarios need, as lines for $GITHUB_ENV
# or `export`:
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

"${compose[@]}" down -v --remove-orphans >&2 2>/dev/null || true
rm -rf "$here/out"
mkdir -p "$here/out"
chmod 777 "$here/out"
if [ -n "${LICENSE_ACTIVATION_CODE:-}" ]; then
  (umask 077; printf 'LICENSE_ACTIVATION_CODE=%s\n' "$LICENSE_ACTIVATION_CODE" > "$here/out/license.env")
fi

fail() {
  echo "::error::$1" >&2
  "${compose[@]}" ps -a >&2
  "${compose[@]}" logs --tail 60 meteroid-api meteroid-worker metering-api >&2
  exit 1
}

# The registries rate-limit per minute, and CI starts 14 of these at once: pull with backoff.
for attempt in 1 2 3 4 5 6; do
  "${compose[@]}" pull --quiet >&2 && break
  [ "$attempt" = 6 ] && fail "could not pull the images"
  echo "pull failed (attempt $attempt), retrying in $((attempt * 20)) s" >&2
  sleep $((attempt * 20))
done
"${compose[@]}" up -d --quiet-pull >&2
# The API writes the file as its own user, readable by it only: read it through the container.
read_key() {
  "${compose[@]}" exec -T meteroid-api cat /out/bootstrap.env 2>/dev/null | sed -n 's/^METEROID_API_KEY=//p'
}
key=
for _ in $(seq 300); do
  key="$(read_key || true)"
  [ -n "$key" ] && curl -fsS -o /dev/null "$base/api/v2/me" -H "Authorization: Bearer $key" && break
  sleep 2
done
[ -n "$key" ] || fail "the API wrote no key to /out/bootstrap.env in 10 minutes"
curl -fsS -o /dev/null "$base/api/v2/me" -H "Authorization: Bearer $key" \
  || fail "the API doesn't answer $base/api/v2/me with its bootstrap key"
echo "::add-mask::$key" >&2

# The worker redeems a license code in the background, against LICENSE_SERVER_URL: wait for it.
if [ -s "$here/out/license.env" ]; then
  outcome=
  for _ in $(seq 90); do
    outcome="$("${compose[@]}" logs --no-color meteroid-worker 2>&1 \
      | grep -oE 'Instance activated with LICENSE_ACTIVATION_CODE|LICENSE_ACTIVATION_CODE was not accepted.*' | head -1 || true)"
    [ -n "$outcome" ] && break
    sleep 2
  done
  [ -n "$outcome" ] || outcome="LICENSE_ACTIVATION_CODE not redeemed in 3 minutes: $("${compose[@]}" logs --no-color meteroid-worker 2>&1 | grep -oE 'LICENSE_ACTIVATION_CODE could not be redeemed yet.*' | tail -1 || true)"
  case "$outcome" in
    "Instance activated"*)
      echo "license: activated" >&2
      # The API loads the stored license on its own (every 10 s while it has none): wait for it,
      # or the first licensed calls and the clock check below are refused.
      loaded=
      for _ in $(seq 30); do
        "${compose[@]}" logs --no-color meteroid-api 2>&1 | grep 'The instance license is valid again' >/dev/null && loaded=1 && break
        sleep 2
      done
      if [ -n "$loaded" ]; then echo "license: loaded by the API" >&2
      elif [ "${TEST_CLOCK_ENABLED:-false}" = true ]; then fail "the API didn't load the license in 60 s"
      else echo "::warning::the API didn't load the license in 60 s" >&2; fi
      ;;
    # The clock needs the license; the other workflows run unlicensed (the `-licensed` ones fail).
    *) if [ "${TEST_CLOCK_ENABLED:-false}" = true ]; then fail "$outcome"; else echo "::warning::$outcome" >&2; fi ;;
  esac
fi

# Metering creates its ClickHouse tables on start; usage reads fail until it serves.
healthy() { [ "$(docker inspect -f '{{.State.Health.Status}}' "$("${compose[@]}" ps -q metering-api)" 2>/dev/null)" = healthy ]; }
for _ in $(seq 150); do healthy && break; sleep 2; done
healthy || fail "metering-api isn't healthy"
[ "$("${compose[@]}" ps --format '{{.State}}' meteroid-worker)" = running ] || fail "meteroid-worker isn't running"

if [ "${TEST_CLOCK_ENABLED:-false}" = true ]; then
  status="$(curl -sS -o "$here/out/test_clock.json" -w '%{http_code}' "$base/api/v2/test_clock" \
    -H "Authorization: Bearer $key")"
  [ "$status" = 200 ] || fail "GET /api/v2/test_clock answered $status: $(cat "$here/out/test_clock.json")"
  echo "test clock: $(cat "$here/out/test_clock.json")" >&2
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
