# 0003. Transactional outbox to the ledger

Status: accepted

## Context

A separate ledger service records every money movement as balanced entries. It must learn that an escrow was funded and that it was released, and it must never miss one or invent one. The marketplace changes the escrow in its own database, so "update the escrow, then publish a message" has two writes that can disagree: a crash between them either loses the event or announces a change that was rolled back. A request-path call to the ledger would also make funding and release depend on the ledger being up.

## Decision

- **Transactional outbox.** `escrow.funded` is inserted into `outbox_events` in the transaction that funds the escrow (the webhook processor), and `escrow.released` in the release transaction. `escrow.refunded` and `payout.paid` follow the same rule ([ADR 0004](0004-disputes-refunds-and-payouts.md)). The event exists if and only if the change committed. The row id is a UUID and is the `eventId`.
- **A relay process, not the request path.** `bin/outbox_relay` polls unpublished rows in batches of 10 with `FOR UPDATE SKIP LOCKED`, sends each body to the SQS standard queue `seleto-ledger-events` and sets `published_at`. Several relays can run at once without sending the same row concurrently, because a locked row is skipped. A failed send increments `attempts`, stores `last_error` and sets `next_attempt_at` with exponential backoff (capped at 5 minutes), so one bad row does not block the others.
- **SQS between the services.** The queue decouples the two services in time: the ledger can be down and catch up, and the marketplace never calls it. A standard queue is enough because ordering is not relied on; each event carries all the data the consumer needs.
- **At-least-once delivery.** If a relay dies after a send and before the row is marked, the row is sent again. SQS standard queues can also deliver a message twice. Exactly-once is not attempted.
- **Consumers dedupe by `eventId`.** The ledger keeps the ids it has applied and ignores a repeat. The marketplace has no consumer-side logic; the contract is the message body documented in the README.
- **Local development uses Floci**, an AWS emulator, through `AWS_ENDPOINT_URL`. The same code runs against SQS by dropping that variable.

## Consequences

- Funding and release do not depend on the queue or the ledger being reachable; a long outage only grows the table of unpublished rows.
- Delivery can lag by up to the poll interval (1 s) plus any backoff, so the ledger is eventually consistent with the marketplace.
- Published rows are kept; nothing prunes the table yet.
- A batch is sent inside one transaction holding the row locks, so a crash can resend up to one batch. That is within at-least-once.
- A failing event is retried for as long as it fails, with at most 5 minutes between tries; there is no dead-letter handling yet, so a permanently failing row needs an operator to read `last_error`.
- The `traceparent` message attribute in the contract is optional and is not sent yet.
