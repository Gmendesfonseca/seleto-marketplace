# 0004. Disputes, refunds and payouts

Status: accepted

## Context

A funded escrow could only be released. It also has to be able to go back to the company, the released money has to reach the candidate, and the two sides can disagree. There is no operator role and no arbiter.

## Decision

- **Money moves only by decision of the party that gives it up.** The company releases; the accepted candidate refunds. Either of them can dispute a `funded` escrow, which only records the reason and who opened it. A disputed escrow ends when one side concedes: the company releases, or the candidate refunds.
- **States.** `pending -> funded -> released | disputed | refunding`, `disputed -> released | refunding`, `refunding -> refunded`. A payout is a separate record, at most one per released escrow, `pending -> paid`. Database check constraints tie the timestamps and ids to the status.
- **`refunding` is committed before the PSP is called.** Release and refund take the escrow row lock and check the status under it, so exactly one of two simultaneous requests wins. There is no way back from `refunding`: after a timeout the PSP may well have accepted the refund, and releasing then would move the same money twice.
- **Same two-transaction shape as funding** ([ADR 0002](0002-fake-psp-and-webhook-idempotency.md)). A short transaction stores the idempotency key, the PSP is called without a lock, a second one stores the PSP id. A crashed or failed attempt is retried with the same key. A webhook that arrives before the id is stored is matched by the payment id (refund) or the echoed payout record id (payout).
- **Webhooks** share the signature check and event-id dedupe of payments. An amount or currency mismatch is recorded as `rejected`; an event for a refund or payout nobody asked for is `ignored`.
- **Ledger events** `escrow.refunded` and `payout.paid` are written to the [outbox](0003-outbox-to-ledger.md) in the transaction that applies the webhook, not when the request is made.

## Consequences

- A dispute that neither side concedes holds the money indefinitely. This is a known limit, not an oversight: deciding it needs an arbiter, which this service does not have.
- A refund the PSP never confirms leaves the escrow `refunding`, and a payout it never confirms stays `pending`. The contract has no failure events and nothing reconciles them yet.
- One row lock per escrow serializes release, dispute, refund and payout creation. The unique index on `payouts.escrow_id` is the backstop against paying twice.
