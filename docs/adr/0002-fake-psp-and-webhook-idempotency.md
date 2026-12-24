# 0002. Fake PSP and webhook idempotency

Status: accepted

## Context

After a company accepts a bid, it funds an escrow through a payment provider (PSP). Real providers confirm payments asynchronously with webhooks, and those webhooks are retried and sometimes sent twice. The marketplace must fund exactly one escrow however many times an event arrives, and must not trust a request just because it reaches the webhook URL. Escrow in this milestone only goes `pending` to `funded`; amounts are integer cents.

## Decision

- **A fake PSP in `psp/`.** A small Rack app with its own Dockerfile and compose service. It takes `POST /payments` (honoring `Idempotency-Key`), then delivers a signed `payment.succeeded` to the callback URL, retries non-2xx answers with bounded exponential backoff, and can send the same event several times (`PSP_DUPLICATE_DELIVERIES`, default 3). We use a fake because it keeps the demo and CI offline and free, and because it can misbehave on demand (duplicates, retries), which a sandbox cannot. The cost is that it only models the behavior we wrote down, so the contract must be re-checked against the real provider's documentation when we pick one.
- **Signature scheme (Stripe style).** Header `Psp-Signature: t=<unix seconds>,v1=<hex>`, with `v1 = HMAC-SHA256(PSP_WEBHOOK_SECRET, "<t>.<raw body>")`. The raw body is verified before it is parsed, the compare is constant time, and a timestamp more than 5 minutes from now (past or future) is refused, so a captured request cannot be replayed later. A forged or missing signature answers `401`, a stale one `400`. The secret is required at boot outside the test environment.
- **Dedupe by event id plus a state check.** `processed_webhook_events` has a unique index on the event id. The event row is inserted in the same transaction that changes the escrow, so a duplicate id answers `200` and changes nothing, and a failure rolls both back so the PSP's retry is processed. The event id alone is not enough: the PSP could emit two different events for one payment, so the escrow is also locked (`SELECT ... FOR UPDATE`) and funded only if it is still `pending`; a second event for a `funded` or `released` escrow is recorded as `processed` (detail `already_funded` or `already_released`), changes nothing and is answered like a duplicate.
- **Mismatch.** If the event's amount or currency differs from the escrow, the event is recorded as `rejected` and the escrow stays `pending`.
- **Funding is idempotent.** `POST /gigs/:id/escrow/fund` locks the escrow, asks the PSP for a payment once with `Idempotency-Key: escrow-<id>`, stores `psp_payment_id`, and returns the same payment on repeats. The lock was first held across the PSP call on purpose: a webhook that arrives before the commit waits on the same row, then sees the stored payment id (superseded, see "Lock no longer held across the PSP call"). The webhook finds the escrow by the `reference` the PSP echoes back and then checks the payment id matches.
- **Unknown payment answers `200`.** An event for a payment we cannot match is stored as `ignored` (`unknown_payment`) and logged. A non-2xx would make the PSP retry an event that can never succeed; the log and the stored row are how it is investigated.

## Consequences

- Funding exactly once rests on three layers: the unique event id, the row lock plus the pending check, and the unique `psp_payment_id` per escrow.
- A slow PSP held one escrow row lock for up to the client timeouts (3 s open, 5 s read); that cost is removed by the section below.
- Gigs awarded before this milestone have no escrow; funding answers `409` for them. There is no backfill because nothing was released to production.
- The webhook secret is shared with the PSP; rotating it needs a window where both are accepted, which is not built.

## Lock no longer held across the PSP call

Status: accepted, amends the funding decision above.

Holding the escrow row lock for the whole PSP round trip tied up a database connection and blocked every webhook and release for that escrow for as long as the PSP took. Funding now runs in three steps:

1. A short transaction locks the escrow, checks it is still `pending` with no payment id, and stores a PSP idempotency key (a UUID, created once) and `funding_requested_at`. The lock is released on commit.
2. The PSP is called outside any transaction, with that stored key.
3. A second short transaction locks the escrow again and stores `psp_payment_id` unless it is already set.

Consequences:

- A webhook can now arrive between steps 1 and 3. It still finds the escrow by the `reference` the PSP echoes. When no payment id is stored yet, it is accepted only for an escrow whose funding was requested (`funding_requested_at` set), and it stores the id from the event while funding the escrow. Step 3 then finds the id in place and changes nothing. A webhook for an escrow nobody asked to fund is still recorded as `ignored` (`unknown_payment`).
- Funding exactly once still holds: the unique event id, the row lock plus the `pending` check in the webhook transaction, and the unique `psp_payment_id`.
- Two fund calls that overlap both reach the PSP, but with the same stored key, so the PSP answers both with one payment. A call that fails after step 1 keeps the key and `funding_requested_at`, and the retry reuses the key.
- A spec checks from a second connection that `SELECT ... FOR UPDATE NOWAIT` on the escrow row succeeds while the PSP client is running.

## What is next

Releasing funded escrow to the candidate (payout, refunds and disputes) and a double-entry ledger so every money movement is recorded as balanced debit and credit entries. Neither is in this milestone.
