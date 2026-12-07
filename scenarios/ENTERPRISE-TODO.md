# Enterprise: what the SDK scenarios need (2026-12-06)

Everything the scenarios in `sdks-root` (Arazzo, run by Respect and by the SDKs of six languages)
found to do in `meteroid-oss/enterprise`. Items 1 to 12 were found on `main` at `ab3cac64`;
enterprise #979 (merged 2026-12-05, on `main` at `e5fde542`) closed all of them but item 8. Paths
are relative to the enterprise repo; `meteroid-rest` is `modules/meteroid/crates/meteroid-rest`.

**Open: item 0 (license).** Item 8 is fixed in v2.4.0. Everything else is done and in the `tip` images; sdks-root's `openapi.json`
is synced from `e5fde542`, with the scenarios that use the new API (`17-contracts`, `18-self-serve`).

---

## Unblocks CI

### 0. Test license: every gate

The scenarios run licensed by the test activation code (`METEROID_TEST_LICENSE_ACTIVATION_CODE`)
and touch most gates. One left out answers `403 feature_not_available` and fails its workflows.
Give the code every gate (the top tier), so a new one doesn't silently break CI. Those the
scenarios hit today: `contract_terms`, `enforced_terms` (lock-in, termination fee; formerly
`contract_terms_full`), `multiple_phases`, `auto_top_ups`, `budgets` (spend limits),
`minimum_commitments`, `retention` (cancellation flow), `portal_self_service`.

### 1. ~~Test license: add contract terms~~ (done 2026-12-05)

The test activation code (`METEROID_TEST_LICENSE_ACTIVATION_CODE`) grants phases and offers but not
contract terms. Every subscription, quote or timeline edit carrying a `term` answers
`403 feature_not_available` "Contract terms are not available for your plan".

- **Do:** add `contract_terms` and `contract_terms_full` to that code's entitlements in the license
  issuer. Configuration, not code.
- **Fails today:** `17-contracts`: `contract-ramp`, `-timeline-edit`, `-quote-ramp`, `-lock-in`,
  `-termination-fee`, `-opt-out-notice` (all `-licensed`); `16-test-clock`: `clock-term-renews-with-uplift`,
  `clock-term-ends`. They all pass on a local build with every gate open.

### 2. ~~Declare `409` on `update_wallet`~~ (done in #979)

Turning auto top-up on without a payment method answers `409 conflict`, but `update_wallet`'s
responses list 200, 400, 401, 403, 404, 422, 429, 500, 503. Respect checks every status against the
spec, so `clock-auto-top-up` fails there.

- **Where:** the auto top-up refusal around `meteroid-rest/src/v2/credits.rs:591`, and the operation's
  utoipa responses.
- **Also:** audit operations for other undeclared statuses, in particular `403 feature_not_available`
  on every gated operation.

---

## Missing from REST v2 (gRPC only today)

### 3. ~~Plan version phases and default term~~ (done in #979: `set_plan_draft_phases`, `set_plan_draft_term`)

`list/set_plan_version_phases` and `get/set_plan_version_term` exist only in gRPC, so "a plan sold
with a ramp and a term" can't be set up or read through v2, and the scenarios can't test phases
within a plan.

- **Do:** `phases` and `term` on `PlanDraft` (write) and `PlanVersion` (read).

### 4. ~~Ending a locked term early~~ (done in #979: `end_term_early` on cancel and its preview)

A lock-in (`cancellation: at_term_end`) refuses an earlier cancellation with 409 "cancel it on that
date, or end it early with a reason". But v2's `CancelSubscription` has only `when` and `reason`:
the override (its reason, refunding the unused advance, waiving the fee and milestones) is gRPC
only (`ee/modules/phases/src/grpc.rs`, `LockInOverride`).

- **Do:** add the override to `CancelSubscription` (and to `preview_cancellation`), or reword the
  error so it doesn't point at something v2 can't do.
- **Where:** `meteroid-store/src/services/subscriptions/lock_in.rs:176`.

### 5. ~~Retention flow configuration~~ (done in #979: settings, offers, reasons)

Settings, reasons and offers of the retention flow are gRPC only, and the flow is disabled by
default, so cancellation through retention can't be tested.

- **Do:** v2 endpoints for the retention flow's configuration.

### 6. ~~Signup plan (customer journey)~~ (done in #979: `signup` on `POST /customers`; the journey itself is still set in the dashboard only)

Assigning a plan automatically when a customer is created can't be read or set through v2
(ADR-0013, around line 1026).

- **Do:** decide: expose the journey in v2, or an option on `POST /customers`.

---

## API design

### 7. ~~No plan charge id in v2, yet a timeline edit requires one~~ (done in #979: `plan_charge` on the subscription's charges)

`set_phases` on a live subscription refuses a product code: "plan charge …: by its id, unless the
phase switches plan". No v2 read gives that id: `Charge`, `ChargePrice` and `SubscriptionCharge`
have none. Only a phase already in the timeline shows `plan_charge` ids, so a subscription without
phases can't have prices scheduled through v2.

- **Do:** accept the product code in a timeline edit, as creation does, or give `SubscriptionCharge`
  (and `Charge`) its id.
- **Scenario:** `contract-timeline-edit-licensed` creates a phase just to read the id.

### 8. ~~A phase at offset 0 disappears from the timeline~~ (done by v2.4.0)

A phase at offset 0 that only sets prices and seat floors becomes the subscription's own rows
(R-193, `written_as_phases`), and its `label` is dropped. A client sends "Launch" then "List" and
reads back only "List"; only the projection shows when the launch price ends. With promotions or
add-ons it is listed, but without its charges and floor.

- **Repro:** a plan with a seats charge at 40 (`ct_seats`), a subscription with 5 seats, a 14-day
  trial and phases `[{offset_months: 0, label: Launch, charges: [{plan_charge: <seats code>,
  price: "20"}]}, {offset_months: 1, label: List}]`: `get_subscription_phases` returns one phase,
  "List"; the projection's first invoice is 10000. A phase-0 `min_seats` is cleared too.
- **Do:** always list the first phase in `get_subscription_phases`, with its label, charges and
  floor, however it is stored: start at billing start, end where the next phase starts. Same for
  phases from a quote's conversion and from a plan's template. Totals unchanged; a set_phases edit
  still replaces only phases that haven't started.
- **Where:** `meteroid-store/src/services/plan_phases.rs`: `written_as_phases` and
  `starts_as_phase` (~628-641), and the offset-0 `retain(!baked)` / `min_seats.clear()` (~955);
  the read in `ee/modules/phases/src/rest/timeline.rs`. ADR-0023 (R-193).
- **Scenarios to flip once done:** `17-contracts` asserts `phases/length == 1` in
  `contract-trial-then-phases`, `-quote-ramp`, `-offer-mid-phase`, and a promotions-only phase 0
  without charges in `contract-ramp`, `-plan-template`.

### 9. ~~`preview_cancellation` doesn't show the termination fee~~ (done in #979: `early_termination.fee`)

With `cancellation: with_fee` (fixed 300), an immediate cancellation previews with
`documents: []`. The real cancellation then bills a final invoice of 300 ("Early termination fee",
one-time).

- **Do:** preview the fee's invoice in `documents`, like the cancellation bills it.

### 10. ~~After a cancellation, the fee reads as a monthly charge~~ (done in #979: `contract_charges`)

`Subscription.charges` then lists "Early termination fee" with `origin: amendment`, `product: ""`,
`cadence: monthly` and a `legacy` model ("a charge without a product").

- **Do:** render it as a one-time charge, or leave it out of `charges`.
- **Where:** v2 subscription render.

### 11. ~~The timeline's `Term` has no cancellation policy~~ (done in #979)

A quote signs a `with_fee` policy (fee 2500). The converted subscription's `term` shows the
renewal and notice but not the policy, and `TermInput` (`set_term`) can't change it.

- **Do:** `cancellation` on `Term`, and on `TermInput`.

---

## Documentation

### 12. ~~Validation rules a client hits without warning~~ (done in #979)

- `CreatePhase.min_seats`: once the first phase sets a seat floor, every later phase must restate it
  (refused otherwise: "sets no seat floor where the first sets one").
- `QuoteTerm.notice_days`: must be shorter than the term (`notice_days < term_months × 28`), so a
  one-month term can't have 30 days' notice.
- `PhaseCharge.plan_charge`: says "by id only in a subscription's timeline"; say also where to find
  the id (or fix item 7).

---

## Not checked again this round

`scenarios/FINDINGS.md` (local) also lists older items (B, C, T sections) from 2026-12-03. The ones
a scenario asserts are fixed: files 01–15 now pass on `tip`. The ones no scenario asserts were not
rechecked, e.g. B7 (`period_start` of arrears-only invoices), B8 (`"number": "draft"`), C9 (closed
enums in responses), C10 (upcoming invoice period), T6 (renewals dated the day after the period
starts), T7 (publish the test clock's spec).

## Outside enterprise

- `meteroid-go#37` (go.mod 1.24): merge.
- perseid `sync` should raise the generated `go` directive itself.
- Rollouts: done (schedule/cancel landed, approval removed).
