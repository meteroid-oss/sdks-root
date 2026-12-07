# Enterprise: what the SDK money-flow scenarios need

What the money-flow scenarios (`11`, `12`, `14`, `16`, `19`) found to do in `meteroid-oss/enterprise`.
Paths are relative to the enterprise repo; `meteroid-rest` is `modules/meteroid/crates/meteroid-rest`.

## Money flows (found 2026-12-07, on `main` at `fde297c`)

The scenarios added for card charges, dunning, refunds, webhooks and tax (`11`, `12`, `14`, `16`,
`19`). All fixed on enterprise `feat/v2-billing-gaps` (based on `fix/one-off-invoice-tax`), whose
scenarios run on `feat/money-flow-scenarios`. The clock workflows of `16` are linted only (no
license locally): they now advance to each invoice's `next_payment_attempt_at`.

### 13. ~~A refund credit note gives no money back to the card~~ (fixed on `feat/v2-billing-gaps`: `refund` on `create_credit_note`)

`create_credit_note` with `type: refund` on an invoice paid by card records `refunded`, but the card
payment keeps `amount_refunded: 0`: the provider refund (`Services::refund_transaction`, and
`record_offline_refund`) is gRPC only.

- **Do:** `POST /invoices/{id}/payments/{payment_id}/refund` (amount, credit note), or refund
  through the provider when a refund note is issued on a payment made online.
- **Fixed:** `refund: {method: payment_method | external, payment?, reference?}` on a refund note
  refunds as it is issued; the note reads `refund_status`. `11:card-payment-refunded` asserts the
  card payment's `amount_refunded == 4900` and the refund's own payment line.

### 14. ~~No second currency through v2~~ (fixed on `feat/v2-billing-gaps`: `GET/PATCH /api/v2/tenant`)

A tenant has the bootstrap currency only (`INSTANCE_BOOTSTRAP_CURRENCY`); `create_customer` with
`currency: EUR` answers `422 validation_failed` "Currency 'EUR' is not available for this tenant"
and no v2 operation adds one. A scenario can't bill in EUR end to end.

- **Do:** tenant currencies in v2 (`GET/PATCH /api/v2/tenant` or `…/currencies`), or a bootstrap
  list (`INSTANCE_BOOTSTRAP_CURRENCIES=USD,EUR`) for test instances.
- **Fixed:** `PATCH /api/v2/tenant` replaces `available_currencies`. `19:billed-in-euros` adds EUR,
  then bills a EUR plan and a one-off invoice in EUR.

### 15. ~~A one-off invoice ignores the customer's tax status~~ (fixed on `fix/one-off-invoice-tax`, in `feat/v2-billing-gaps`)

A customer `exempt` (with `exemption_reason`) or `reverse_charge`: its subscription invoices carry
`taxes[0].exemption` (`tax_exempt`, `reverse_charge`), but an invoice from `create_invoice` reads
`{"name": "Tax", "rate": "0"}` without the exemption or its legal mention, and a line's `tax_rate`
is charged to a reverse-charge customer (20% → 60.00 VAT on 300.00).

- **Do:** apply the customer's status (and `custom_rates`) to one-off lines as to subscription ones.
- **Fixed:** `19:tax-exempt-association` (`one-off-invoice`) passes; `19:eu-reverse-charge` asserts a
  one-off line typed at 20% is not taxed. A one-off draft also refreshes (200, was 422), retaxed by
  the customer's status: `19:one-off-draft-retaxed`.

### 16. ~~A plan change's checkout can't be completed on the test gateway~~ (fixed on `feat/v2-billing-gaps`)

`complete_checkout_session` completes `self_serve` and `subscription_activation` checkouts only; the
checkout `change_plan` answers with (`checkout_required`) gets `409` "Only a checkout creating or
activating a subscription is completed through the API". The paid upgrade can't be tested.

- **Do:** complete `plan_change` checkouts too (`services/test_gateway_checkout.rs`).
- **Fixed:** plan-change and add-on checkouts complete too. `14:upgrade-checkout-required` completes
  it and asserts the new plan; the unpaid first period is cancelled by a `plan_change` credit note
  and billed again on the new plan (an `adjustment` invoice, 19.99), paid by the checkout's card.

### 17. ~~The next payment retry is not readable~~ (fixed on `feat/v2-billing-gaps`)

`Invoice` has no `next_payment_attempt_at` (nor the attempt number): an integrator can't show "we'll
retry on …", and a test can't advance to the retry. `16:clock-card-decline-recovered` and
`-retries-exhausted` advance to a `due_date` set past the retries with `net_terms` instead.

- **Do:** `next_payment_attempt_at` on `Invoice` (absent once none is planned).
- **Fixed:** `next_payment_attempt_at`, and on a single read `payment_attempt_count` and
  `dunning_status` (`retrying`, `stopped`, `exhausted`, `paused`); `auto_collection` turns the
  charges off and on (`PATCH /invoices/{id}`). The two clock workflows advance to
  `next_payment_attempt_at` (no more `net_terms`); `16:clock-card-dunning-paused` pauses mid-dunning,
  `11:invoice-auto-collection-paused` patches it without the clock.

### 18. ~~The dunning policy is not in v2~~ (fixed on `feat/v2-billing-gaps`, `x-internal`)

Retry days and the exhausted action (`dunning_policy`, Enterprise) are set in the dashboard only.
With the default, `16:clock-card-retries-exhausted` can only assert that the subscription stays
`active`; "cancelled after the last retry" can't be tested.

- **Do:** `GET/PATCH /api/v2/dunning-policy`.
- **Fixed:** `GET/PATCH /api/v2/dunning-policy`, a policy other than the default gated by
  `retention` (403 `feature_not_available`). `16:clock-card-retries-cancel-subscription` sets one
  retry then `cancel_subscription`, and saves the default back; `11:dunning-policy` reads it and
  accepts 200 or 403 for a custom one (CI's main pass is licensed, a local stack is not).

### 19. ~~Credit notes can't be voided or finalized through v2~~ (fixed on `feat/v2-billing-gaps`)

`IssuedStatus::Draft` says "finalized later (from the dashboard)", and there is no void operation
(`credit_note.voided` is an event type, `voided_at` a field).

- **Do:** `POST /credit-notes/{id}/finalize` and `/void`.
- **Fixed:** both, 409 `conflict` in another status. `11:credit-note-drafted-then-voided`.

Also seen: after `mark_invoice_uncollectible`, `record_invoice_payment` answered
`409 invoice_not_finalized`. Fixed on `feat/v2-billing-gaps`: the payment is taken, the invoice
finalized again (`invoice.write_off_reversed`); a void invoice still refuses it.
`11:invoice-written-off` asserts the late payment paying it.

Also seen on an unlicensed instance (`feat/v2-billing-gaps`, local stack): `GET /api/v2/me` answers
`instance.license.id: null` and `expires_at: null`, which `MeLicense` types as plain strings, so
Respect's schema check fails `01:credentials`. CI runs licensed, where both are set.
