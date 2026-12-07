# Enterprise: what the SDK money-flow scenarios need

What the money-flow scenarios (`11`, `12`, `14`, `16`, `19`) found to do in `meteroid-oss/enterprise`.
Paths are relative to the enterprise repo; `meteroid-rest` is `modules/meteroid/crates/meteroid-rest`.

## Money flows (found 2026-12-07, on `main` at `fde297c`)

The scenarios added for card charges, dunning, refunds, webhooks and tax (`11`, `12`, `14`, `16`,
`19`). The clock workflows of `16` were linted only (no license locally): their dates follow
`DunningPolicy::default()` (retries 3, 5, 7 days after each decline) and the test clock's stops.

### 13. A refund credit note gives no money back to the card

`create_credit_note` with `type: refund` on an invoice paid by card records `refunded`, but the card
payment keeps `amount_refunded: 0`: the provider refund (`Services::refund_transaction`, and
`record_offline_refund`) is gRPC only.

- **Do:** `POST /invoices/{id}/payments/{payment_id}/refund` (amount, credit note), or refund
  through the provider when a refund note is issued on a payment made online.
- **Scenario:** `11:card-payment-refunded` asserts `payments/0/amount_refunded == 0`: flip to the
  refunded amount.

### 14. No second currency through v2

A tenant has the bootstrap currency only (`INSTANCE_BOOTSTRAP_CURRENCY`); `create_customer` with
`currency: EUR` answers `422 validation_failed` "Currency 'EUR' is not available for this tenant"
and no v2 operation adds one. A scenario can't bill in EUR end to end.

- **Do:** tenant currencies in v2 (`GET/PATCH /api/v2/tenant` or `…/currencies`), or a bootstrap
  list (`INSTANCE_BOOTSTRAP_CURRENCIES=USD,EUR`) for test instances.
- **Scenario:** `19-tax` runs in USD; add a EUR workflow once possible.

### 15. A one-off invoice ignores the customer's tax status

A customer `exempt` (with `exemption_reason`) or `reverse_charge`: its subscription invoices carry
`taxes[0].exemption` (`tax_exempt`, `reverse_charge`), but an invoice from `create_invoice` reads
`{"name": "Tax", "rate": "0"}` without the exemption or its legal mention, and a line's `tax_rate`
is charged to a reverse-charge customer (20% → 60.00 VAT on 300.00).

- **Do:** apply the customer's status (and `custom_rates`) to one-off lines as to subscription ones.
- **Scenario:** `19:tax-exempt-association`, step `one-off-invoice`, fails today.

### 16. A plan change's checkout can't be completed on the test gateway

`complete_checkout_session` completes `self_serve` and `subscription_activation` checkouts only; the
checkout `change_plan` answers with (`checkout_required`) gets `409` "Only a checkout creating or
activating a subscription is completed through the API". The paid upgrade can't be tested.

- **Do:** complete `plan_change` checkouts too (`services/test_gateway_checkout.rs`).
- **Scenario:** `14:upgrade-checkout-required` asserts the 409: then complete it, assert the plan.

### 17. The next payment retry is not readable

`Invoice` has no `next_payment_attempt_at` (nor the attempt number): an integrator can't show "we'll
retry on …", and a test can't advance to the retry. `16:clock-card-decline-recovered` and
`-retries-exhausted` advance to a `due_date` set past the retries with `net_terms` instead.

- **Do:** `next_payment_attempt_at` on `Invoice` (absent once none is planned).

### 18. The dunning policy is not in v2

Retry days and the exhausted action (`dunning_policy`, Enterprise) are set in the dashboard only.
With the default, `16:clock-card-retries-exhausted` can only assert that the subscription stays
`active`; "cancelled after the last retry" can't be tested.

- **Do:** `GET/PATCH /api/v2/dunning-policy`.

### 19. Credit notes can't be voided or finalized through v2

`IssuedStatus::Draft` says "finalized later (from the dashboard)", and there is no void operation
(`credit_note.voided` is an event type, `voided_at` a field).

- **Do:** `POST /credit-notes/{id}/finalize` and `/void`.

Also seen, not filed: after `mark_invoice_uncollectible`, `record_invoice_payment` answers
`409 invoice_not_finalized`, so a late payment of a written-off invoice can't be recorded
(`11:invoice-written-off` asserts it). Intended?
