# Scenarios

What integrators do with the Meteroid API, end to end, as [Arazzo 1.0](https://spec.openapis.org/arazzo/latest.html)
workflows. One file per billing model or area; one workflow per scenario.

They run in two ways, both in `.github/workflows/scenarios.yml` against a throwaway instance of
the `tip` images:

- **Over HTTP** with [Redocly Respect](https://redocly.com/docs/respect) (`run.sh`). Respect checks
  each step's success criteria, and every response against the spec's schema, which catches the
  spec and the server disagreeing.
- **Through each SDK:** perseid compiles them into each SDK's tests (`workflows` in
  `perseid.toml`); `sdk-test.sh` runs them. The tests read `METEROID_TEST_BASE_URL`,
  `METEROID_TEST_API_KEY` and `METEROID_TEST_INPUT_<NAME>` (`API_KEY`, `TODAY`, `MONTHS_AGO_2`…),
  and are skipped without them.

## Run

`stack/up.sh` starts a fresh instance (`stack/compose.yml`: the `tip` images, or
`METEROID_VERSION`) with a tenant and a fixed API key, waits until it serves, and prints the env
both runners read. The key is in `stack/compose.yml` (`INSTANCE_BOOTSTRAP_API_KEY`), so
`docker compose -f scenarios/stack/compose.yml up` works too:

```sh
set -a; eval "$(scenarios/stack/up.sh)"; set +a
scenarios/run.sh                                                    # Respect, every file
SCENARIOS=02-seats.arazzo.yaml scenarios/run.sh --verbose           # one file
SPEC=../enterprise/ee/spec/api/v2/openapi.json scenarios/run.sh     # an unreleased spec

perseid generate typescript --out out
scenarios/sdk-test.sh typescript main                               # through an SDK

docker compose -p meteroid-scenarios down -v                        # stop it
```

The `clock-…` workflows need an instance of their own, with the test clock and an ephemeral
license (`LICENSE_ACTIVATION_CODE`, passed on to the instance), then run alone:

```sh
set -a; eval "$(TEST_CLOCK_ENABLED=true LICENSE_ACTIVATION_CODE=… scenarios/stack/up.sh)"; set +a
SCENARIOS=16-test-clock.arazzo.yaml scenarios/run.sh
scenarios/sdk-test.sh typescript clock
```

Against another instance, set `METEROID_BASE_URL` and `METEROID_API_KEY` (a secret key of a
sandbox tenant) for `run.sh` yourself.

## Writing one

- **Build everything a scenario needs through the API.** A scenario seeds nothing and assumes
  nothing in the tenant: it is also the guide for an integrator starting from scratch.
- **Suffix every code and external id with `{$inputs.run}`**, so runs never collide on one tenant.
  A code used as a map key (a managed quantity in `quantities`, a level in `levels`) cannot be
  suffixed: give it a fixed code, created with `$statusCode == 201 || $statusCode == 409` so a
  rerun reuses it.
- **Interpolate only in values.** `"acme-{$inputs.run}"` works in a parameter or a body, not in a
  criterion's literal nor in a map key.
- **Assert outcomes, not just statuses.** An invoice's total, an MRR, a status: each in minor units
  (cents), with the arithmetic in a comment.
- **Dates come from inputs** (`today`, `tomorrow`, `months_ago_2`), which `run.sh` computes: Arazzo
  has no date arithmetic. A subscription started in the past bills each period since.
- **Poll asynchronous results** (metering, webhooks) with `onFailure: retry`, never a fixed sleep.
- **Stay in the subset perseid compiles:** steps by `operationId`; literal parameters and bodies,
  with expressions only in scalar values; outputs from `$statusCode` and `$response.body#/…`;
  criteria comparing one of them to a literal, joined by `||` at most; `retry` on failure. Auth is the workflow's
  `x-security` (Respect's); the SDKs take their key from the environment.
- **Time passes through the test clock**, two `x-internal` operations of the spec that the SDKs
  leave out: their steps run as plain HTTP calls (`operationId: advance_test_clock`). The clock is
  the instance's and
  only moves forward:
  - advance to a date of the workflow's own subscription, read from a step, at `T23:00:00Z`
    (renewals fire at the time of day the subscription was created);
  - for an invoice, advance to its `finalized_on` (upcoming invoice), not to the period's end;
  - for a payment retry, advance to the invoice's `next_payment_attempt_at`, as it is (a
    date-time), not to a number of days counted from the policy;
  - advance with `wait: false` (202), then poll `get_test_clock` until `advancing_to == null` and
    `unsettled_days/length == 0`;
  - name the workflow `clock-…`: CI runs those apart, on a fresh instance, one at a time.

## Catalogue

| File | Business model (anonymized) | Workflows |
|---|---|---|
| `01-integration` | any | credentials, customer lifecycle, idempotent retry, problem codes, pagination |
| `02-seats` | seat-based SaaS | catalog to cancellation, back-billed periods |
| `03-usage` | usage-based | metric, metered plan, deduplicated events |
| `04-commercial` | any | upgrade unlocking a feature, add-on + coupon, promotional credit |
| `05-collab-suite` | team collaboration (Slack, Notion) | price rise in a new version, free → pro, trials, seats, annual switch, security add-on, downgrade and cancel revoked |
| `06-sales-crm` | CRM (Salesforce, HubSpot) | feature gating, seat minimums, negotiated contract, contact packs, upgrade keeping the deal, overrides, quotes |
| `07-llm-api` | LLM API (OpenAI, Anthropic) | credits bought, usage drawn from credit, credit running out, account closed, rate card, included credits |
| `08-data-warehouse` | data warehouse (Snowflake, Databricks) | compute credits on demand, capacity drawdown and overage, contract price, upgrade to capacity |
| `09-cloud-hosting` | frontend cloud (Vercel, Netlify) | included usage and overage, graduated builds, levels, members, cancellation |
| `10-observability` | observability (Datadog) | per host, log volume tiers, annual commit vs on demand, APM add-on, back-billing, event corrections |
| `11-payments-platform` | payments (Stripe, Adyen) | percentage + fixed fee, negotiated rates, volume tiers, disputes, manual invoices, voids, card payment refunded to the card, write-off reversed by a late payment, credit note drafted then voided, automatic collection paused, dunning policy |
| `12-communications-api` | communications API (Twilio) | rates by country, volume discount, prepaid balance, usage corrections, webhooks, business events delivered and signed |
| `13-email-marketing` | email marketing (Mailchimp, Brevo) | contact levels, overage, send limits, send packs, pay as you go |
| `14-consumer-subscription` | consumer (Netflix, Spotify) | plans, checkout (abandoned, paid), upgrade sold at a checkout and paid, annual switch, downgrade, coupon, cancellation, refund |
| `15-dev-platform` | developer platform (GitHub, CircleCI) | free limits with grace, upgrade, plans per workspace, overrides |
| `16-test-clock` | any (test instance only) | usage invoiced at period end, renewal, trial converting, cancellation taking effect, credit lapsing, cards and top-ups, ramps and terms, renewals charged to a card, decline recovered, retries exhausted (each retry when the invoice plans it), dunning paused mid-way, subscription cancelled by the dunning policy, price rollout, coupon ending, seats renewing, final invoice |
| `17-contracts` | sales-led contracts | ramps, timeline edits, quotes, lock-in, termination fee, opt-out notice, plan templates |
| `18-self-serve` | any | cancel flow configuration, sign-up plan |
| `19-tax` | SaaS selling in Europe | VAT at the customer's rate, reverse charge, exempt customer (subscription and one-off invoices), draft retaxed on refresh, billed in EUR |

Webhook deliveries go to `receiver` (`stack/receiver/receiver.py`), which answers 2xx only to a
valid Standard Webhooks signature for the secret in its URL (`http://receiver:8080/hook?secret=…`).

Workflows ending in `-licensed` need an Enterprise license: without one they fail with 403 `feature_not_available`.

## Runner limits (Redocly Respect)

- No negative literals in criteria (`== -1000` is refused): assert `< 0` and the positive fields.
- A field left out of a response can't be asserted absent: `== null` fails on a pointer that
  reaches no value (`next_payment_attempt_at`, `dunning_status` once there is none). `== null`
  works only on a field sent as `null`.
- All workflows of a file share one `run`: prefix codes per workflow too.
- Codes with their own pattern (credit units: `^[A-Z][A-Z0-9_]{3,15}$`) can't carry the run
  suffix: fixed codes, created with `201 || 409`.
- `--workflow` needs the workflow in every file: run one file with `SCENARIOS=<file>`.
- With two source descriptions, `x-security`'s `schemeName` must name its source:
  `$sourceDescriptions.meteroid.bearer_auth`.
- An advance that waits can take minutes: `run.sh` raises `--max-fetch-timeout` (40 s by default)
  in case one does.
