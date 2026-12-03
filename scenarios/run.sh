#!/usr/bin/env bash
# Runs the scenarios against a live Meteroid over HTTP with Redocly Respect, which also checks every
# response against the spec's schema.
#
#   METEROID_BASE_URL=http://localhost:8084 METEROID_API_KEY=sk_… scenarios/run.sh [respect args…]
#
# SPEC=<path> runs them against another spec than ../openapi.json (e.g. enterprise's
# ee/spec/api/v2/openapi.json before it is pushed here). Extra arguments go to `respect`, e.g.
# `--verbose`. SCENARIOS=02-seats.arazzo.yaml runs one file (`--workflow` needs it in every file).
# The clock workflows advance without waiting and poll; the timeouts cover a waiting advance too.
set -euo pipefail
# GNU date (Linux, CI); on macOS install coreutils and put its gnubin first in PATH.

: "${METEROID_BASE_URL:?set METEROID_BASE_URL, e.g. http://localhost:8084}"
: "${METEROID_API_KEY:?set METEROID_API_KEY to a secret key of the tenant}"
RESPECT_VERSION="${RESPECT_VERSION:-2.87.0}"

here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/scenarios"
cp "$here"/*.arazzo.yaml "$work/scenarios/"
cp "${SPEC:-$here/../openapi.json}" "$work/openapi.json"
# The test endpoints (x-internal: the test clock), as their own source description.
python3 "$here/testing-spec.py" "$work/openapi.json" "$work/scenarios/testing.openapi.json" >/dev/null

# Unique per run: every code and external id carries it, so runs never collide on one tenant.
run="${SCENARIO_RUN:-$(date -u +%Y%m%d%H%M%S)-$RANDOM}"

cd "$work/scenarios"
npx --yes "@redocly/cli@$RESPECT_VERSION" respect ${SCENARIOS:-./*.arazzo.yaml} \
  --server "meteroid=$METEROID_BASE_URL" --server "testing=$METEROID_BASE_URL" \
  --input "api_key=$METEROID_API_KEY" \
  --max-fetch-timeout 660000 --execution-timeout 7200000 \
  --input "run=$run" \
  --input "today=$(date -u +%F)" \
  --input "tomorrow=$(date -u -d tomorrow +%F)" \
  --input "months_ago_1=$(date -u -d "$(date -u +%Y-%m-01) -1 month" +%F)" \
  --input "months_ago_2=$(date -u -d "$(date -u +%Y-%m-01) -2 months" +%F)" \
  "$@"
