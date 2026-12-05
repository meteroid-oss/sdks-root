# Enterprise: what the SDK scenarios need (2026-12-05)

Everything the scenarios in `sdks-root` (Arazzo, run by Respect and by the SDKs of six languages)
found to do in `meteroid-oss/enterprise`, as of `main` at `ab3cac64` and the `tip` images. Each item
says what, where, why, and how to check it. Paths are relative to the enterprise repo;
`meteroid-rest` is `modules/meteroid/crates/meteroid-rest`.

State of CI on `sdks-root` `feat/scenarios` (7b15dd6): files 01–15 pass everywhere. What fails is
item 1 (18 failures, all one 403) and item 2 (Respect clock pass).

---

## Unblocks CI

### 1. Test license: add contract terms

The test activation code (`METEROID_TEST_LICENSE_ACTIVATION_CODE`) grants phases and offers but not
contract terms. Every subscription, quote or timeline edit carrying a `term` answers
`403 feature_not_available` "Contract terms are not available for your plan".

- **Do:** add `contract_terms` and `contract_terms_full` to that code's entitlements in the license
  issuer. Configuration, not code.
- **Fails today:** `17-contracts`: `contract-ramp`, `-timeline-edit`, `-quote-ramp`, `-lock-in`,
  `-termination-fee`, `-opt-out-notice` (all `-licensed`); `16-test-clock`: `clock-term-renews-with-uplift`,
  `clock-term-ends`. They all pass on a local build with every gate open.

### 2. Declare `409` on `update_wallet`

Turning auto top-up on without a payment method answers `409 conflict`, but `update_wallet`'s
responses list 200, 400, 401, 403, 404, 422, 429, 500, 503. Respect checks every status against the
spec, so `clock-auto-top-up` fails there.

- **Where:** the auto top-up refusal around `meteroid-rest/src/v2/credits.rs:591`, and the operation's
  utoipa responses.
- **Also:** audit operations for other undeclared statuses, in particular `403 feature_not_available`
  on every gated operation.

---

## Missing from REST v2 (gRPC only today)

### 3. Plan version phases and default term

`list/set_plan_version_phases` and `get/set_plan_version_term` exist only in gRPC, so "a plan sold
with a ramp and a term" can't be set up or read through v2, and the scenarios can't test phases
within a plan.

- **Do:** `phases` and `term` on `PlanDraft` (write) and `PlanVersion` (read).

### 4. Ending a locked term early

A lock-in (`cancellation: at_term_end`) refuses an earlier cancellation with 409 "cancel it on that
date, or end it early with a reason". But v2's `CancelSubscription` has only `when` and `reason`:
the override (its reason, refunding the unused advance, waiving the fee and milestones) is gRPC
only (`ee/modules/phases/src/grpc.rs`, `LockInOverride`).

- **Do:** add the override to `CancelSubscription` (and to `preview_cancellation`), or reword the
  error so it doesn't point at something v2 can't do.
- **Where:** `meteroid-store/src/services/subscriptions/lock_in.rs:176`.

### 5. Retention flow configuration

Settings, reasons and offers of the retention flow are gRPC only, and the flow is disabled by
default, so cancellation through retention can't be tested.

- **Do:** v2 endpoints for the retention flow's configuration.

### 6. Signup plan (customer journey)

Assigning a plan automatically when a customer is created can't be read or set through v2
(ADR-0013, around line 1026).

- **Do:** decide: expose the journey in v2, or an option on `POST /customers`.

---

## API design

### 7. No plan charge id in v2, yet a timeline edit requires one

`set_phases` on a live subscription refuses a product code: "plan charge …: by its id, unless the
phase switches plan". No v2 read gives that id: `Charge`, `ChargePrice` and `SubscriptionCharge`
have none. Only a phase already in the timeline shows `plan_charge` ids, so a subscription without
phases can't have prices scheduled through v2.

- **Do:** accept the product code in a timeline edit, as creation does, or give `SubscriptionCharge`
  (and `Charge`) its id.
- **Scenario:** `contract-timeline-edit-licensed` creates a phase just to read the id.

### 8. A phase at offset 0 disappears from the timeline

A phase at offset 0 that only sets prices and seat floors becomes the subscription's own rows
(R-193, `written_as_phases`), and its `label` is dropped. A client sends "Launch" then "List" and
reads back only "List"; only the projection shows when the launch price ends. With promotions or
add-ons it is listed, but without its charges and floor.

- **Do:** always list the first phase in `get_subscription_phases`, with its label, charges and
  floor, however it is stored.
- **Where:** `meteroid-store/src/services/plan_phases.rs:629-641`.

### 9. `preview_cancellation` doesn't show the termination fee

With `cancellation: with_fee` (fixed 300), an immediate cancellation previews with
`documents: []`. The real cancellation then bills a final invoice of 300 ("Early termination fee",
one-time).

- **Do:** preview the fee's invoice in `documents`, like the cancellation bills it.

### 10. After a cancellation, the fee reads as a monthly charge

`Subscription.charges` then lists "Early termination fee" with `origin: amendment`, `product: ""`,
`cadence: monthly` and a `legacy` model ("a charge without a product").

- **Do:** render it as a one-time charge, or leave it out of `charges`.
- **Where:** v2 subscription render.

### 11. The timeline's `Term` has no cancellation policy

A quote signs a `with_fee` policy (fee 2500). The converted subscription's `term` shows the
renewal and notice but not the policy, and `TermInput` (`set_term`) can't change it.

- **Do:** `cancellation` on `Term`, and on `TermInput`.

---

## Documentation

### 12. Validation rules a client hits without warning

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
