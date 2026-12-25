# seleto-marketplace

[![CI](https://github.com/Gmendesfonseca/seleto-marketplace/actions/workflows/ci.yml/badge.svg)](https://github.com/Gmendesfonseca/seleto-marketplace/actions/workflows/ci.yml)

Freelance gig marketplace for Seleto, built as a Rails API: companies post gigs, candidates bid, and the company accepts one bid.

## Where it fits

| Repo | Role |
| --- | --- |
| `seleto-backend` | Owns identity: sign-in, sign-up, and the JWTs this service verifies |
| `seleto-notifications` | Notification delivery |
| `seleto-mfe` | Front end |
| `seleto-ledger` | Consumes the escrow events this service publishes (see [Events](#events)) |
| `seleto-marketplace` (this repo) | Gigs, bids, bid acceptance, escrow funding, release, disputes, refunds and payouts |

This service has no users table. It trusts the access token issued by `seleto-backend` and stores only the opaque `companyId` and `profileId` strings from it. See [ADR 0001](docs/adr/0001-rails-for-the-marketplace.md).

## Run with Docker

Everything runs in containers; no local Ruby is needed.

```sh
docker compose up app psp relay  # Postgres + API on http://127.0.0.1:3000, fake PSP on :4000, outbox relay + Floci
curl http://127.0.0.1:3000/health

scripts/rails.sh bash -c 'RAILS_ENV=test bin/rails db:prepare && bundle exec rspec'  # tests (Postgres starts alongside)
scripts/rails.sh bundle exec rubocop  # lint
scripts/rails.sh bin/rails db:migrate # any other command
```

Set `APP_PORT` (and `PSP_PORT`) to publish on other host ports. `docker compose down -v` removes the containers and the database volume.

Configuration:

| Variable | Purpose |
| --- | --- |
| `JWT_SECRET` | HS256 secret shared with `seleto-backend`. Required outside the test environment; the app refuses to boot without it. |
| `DB_HOST`, `DB_USER`, `DB_PASSWORD` | Postgres connection |
| `SECRET_KEY_BASE` | Required in production |
| `PSP_WEBHOOK_SECRET` | Shared HMAC secret for PSP webhooks. Required outside the test environment; the app refuses to boot without it. |
| `PSP_URL`, `PSP_CALLBACK_URL` | Where to reach the PSP, and the webhook URL it is told to call back |
| `LEDGER_URL` | Base URL of the ledger service (for example `http://ledger:8080`), read server-side by the balances endpoint. Optional: when unset the app boots and that endpoint answers `502`. |
| `AWS_ENDPOINT_URL`, `AWS_REGION`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | SQS access for the outbox relay. Compose points the endpoint at Floci, an AWS emulator that is only reachable inside the compose network. |
| `SQS_QUEUE_NAME` | Queue the relay publishes to (default `seleto-ledger-events`) |

The production image is the default `docker build .` target and runs as a non-root user.

## Authentication

Send `Authorization: Bearer <access token>`. Tokens must be HS256, carry `exp`, `sub`, `profileId` and `typ: "access"`. Refresh tokens, untyped tokens, other algorithms (including `none`) and bad signatures get `401`.

A token with a non-null `companyId` belongs to a company user; a token with `companyId: null` belongs to a candidate.

## API

Errors are JSON: `{"error": "<code>"}` or `{"errors": {"<field>": [...]}}` for validation.

List endpoints return at most 100 items per request. For the next page, pass the last `id` received: `?before=<id>` on the newest-first lists (`GET /gigs`, `GET /bids/mine`) and `?after=<id>` on the oldest-first `GET /gigs/:gig_id/bids`. A cursor that is not an integer is ignored.

| Method and path | Who | Result |
| --- | --- | --- |
| `GET /health` | anyone | `200 {"status":"ok"}` |
| `POST /gigs` | company | `201` gig; `403` for candidates; `422` on invalid input |
| `GET /gigs` | any authenticated user | `200` open gigs, newest first |
| `GET /gigs?mine=true` | company | `200` every gig of the caller's company in any status, newest first; `403` for candidates |
| `GET /bids/mine` | candidate | `200` the caller's bids, newest first, each with `gig: {id, title, status}`; `403` for companies |
| `POST /gigs/:gig_id/bids` | candidate | `201` bid; `404` unknown gig; `409` gig not open; `422` invalid or duplicate bid |
| `GET /gigs/:gig_id/bids` | owning company | `200` bids; `404` for any other company; `403` for candidates |
| `POST /gigs/:gig_id/bids/:id/accept` | owning company | `200` `{gig, bid}`; `404` for any other company; `409` if already awarded; `403` for candidates |
| `GET /gigs/:gig_id/escrow` | owning company, or the accepted candidate | `200` escrow; `404` for any other company; `403` for any other candidate; `409` if the gig has no escrow yet |
| `POST /gigs/:gig_id/escrow/fund` | owning company | `201` escrow with its `psp_payment_id` on the first call, `200` with the same payment on repeats; `404` for any other company; `409` if not awarded; `502` if the PSP is down; `403` for candidates |
| `POST /gigs/:gig_id/escrow/release` | owning company | From `funded` or `disputed`: `200` escrow with `status: released` and `released_at`; `404` for any other company; `409` `escrow_not_funded`, `already_released`, `refund_in_progress` or `already_refunded`; `403` for candidates |
| `POST /gigs/:gig_id/escrow/dispute` `{"reason"}` | owning company or accepted candidate | From `funded`: `200` escrow with `status: disputed`; `422` for a blank reason or one over 1000 characters; `404` for anyone else; `409` `escrow_not_funded`, `already_disputed`, `already_released`, `refund_in_progress` or `already_refunded` |
| `POST /gigs/:gig_id/escrow/refund` | accepted candidate | From `funded` or `disputed`: `201` escrow with `status: refunding`; `200` once the PSP has already answered; `404` for any other candidate; `403` for companies; `409` `escrow_not_funded`, `already_released` or `already_refunded`; `502` if the PSP is down (the escrow stays `refunding`, call again) |
| `POST /gigs/:gig_id/escrow/payout` | accepted candidate | From `released`: `201` escrow with `payout_status: pending`; `200` once the PSP has already answered; `404` for any other candidate; `403` for companies; `409` `escrow_not_released`; `502` if the PSP is down (call again) |
| `GET /gigs/:gig_id/balances` | owning company, or the candidate whose bid was accepted | `200` `{escrow, candidate_payable}`, each `{account, balance_cents}` read from the ledger (`null` when the ledger has no such account yet); `404` for anyone else; `409` `gig_not_awarded`; `502` `ledger_unavailable` if the ledger is down, slow or not configured |
| `POST /webhooks/psp` | the PSP (HMAC, no JWT) | `200` processed, ignored or duplicate; `401` bad or missing signature; `400` stale timestamp or malformed event |

The escrow JSON is `id`, `gig_id`, `amount_cents`, `currency`, `status`, `psp_payment_id`, `funded_at`, `released_at`, `disputed_at`, `dispute_reason`, `disputed_by` (`company` or `candidate`), `refunded_at` and `payout_status` (`null`, `pending` or `paid`). Every escrow endpoint answers `409` `gig_not_awarded` when the gig has no escrow.

Accepting a bid marks the gig `awarded`, the bid `accepted` and the other bids `rejected` in one transaction under a row lock on the gig, so two concurrent accepts cannot both succeed. The same transaction creates the gig's `pending` escrow for the accepted amount, in integer cents.

## How payments work

After accept, the company funds the escrow through the payment provider (PSP). This repo ships a fake PSP in `psp/` so the whole flow runs locally; see [ADR 0002](docs/adr/0002-fake-psp-and-webhook-idempotency.md) for the reasoning.

```mermaid
sequenceDiagram
    participant C as Company
    participant M as Marketplace
    participant P as PSP
    C->>M: POST /gigs/:id/escrow/fund
    M->>M: short transaction: store idempotency key, mark funding requested
    M->>P: POST /payments (Idempotency-Key: stored key, no lock held)
    P-->>M: {id, status: pending}
    M->>M: short transaction: store psp_payment_id
    M-->>C: 201 escrow with psp_payment_id
    P->>M: POST /webhooks/psp payment.succeeded (signed)
    M->>M: verify signature and timestamp
    M->>M: store event id (unique), lock escrow, pending -> funded, write escrow.funded to the outbox
    M-->>P: 200
    P->>M: same event again (retry or duplicate)
    M-->>P: 200, no change
```

- **Idempotent funding.** Funding twice returns the same payment; the PSP also receives a stored `Idempotency-Key`, so it never charges twice. No database lock is held while the PSP answers, and a webhook that arrives before the payment id is stored is still matched by the `reference` the PSP echoes.
- **Signed webhooks.** The header is `Psp-Signature: t=<unix seconds>,v1=<hex>`, where `v1` is HMAC-SHA256 over `<t>.<raw body>` with `PSP_WEBHOOK_SECRET`. It is compared in constant time and a timestamp more than 5 minutes off is refused as a replay.
- **Duplicates are harmless.** Each event id is stored once (unique index); a repeat answers `200` and changes nothing. Two different events for the same payment still fund the escrow once, because the escrow is locked and checked.
- **Amount or currency mismatch** records the event as `rejected` and leaves the escrow `pending`.
- **Unknown payment** answers `200` and is logged, so the PSP stops retrying an event that can never match.

### Disputes, refunds and payouts

Money moves only by decision of the party that gives it up. See [ADR 0004](docs/adr/0004-disputes-refunds-and-payouts.md).

```mermaid
stateDiagram-v2
    [*] --> pending
    pending --> funded: payment.succeeded
    funded --> released: company releases
    funded --> disputed: either party disputes
    funded --> refunding: candidate refunds
    disputed --> released: company concedes
    disputed --> refunding: candidate concedes
    refunding --> refunded: refund.succeeded
```

A released escrow can then be paid out to the candidate, once: the payout goes `pending` to `paid` on `payout.succeeded`. A company that wants its money back opens a dispute. **There is no arbiter:** neither side can force the other, so a dispute nobody concedes keeps the money held indefinitely.

The fake PSP also takes `POST /refunds {payment_id, amount_cents, currency}` (full refund of a succeeded payment) and `POST /payouts {reference, amount_cents, currency}`, both with an `Idempotency-Key`, and confirms them with signed `refund.succeeded` and `payout.succeeded` webhooks, with the same retries and duplicates as payments. Refund events go to the payment's callback URL and payout events to `PSP_PAYOUT_CALLBACK_URL`.

Fake PSP knobs (`psp` service environment): `PSP_DUPLICATE_DELIVERIES` (default 3, or `duplicate_deliveries` in the create request), `PSP_DELIVERY_DELAY` seconds (default 1), `PSP_MAX_ATTEMPTS` (default 5) and `PSP_RETRY_BASE_DELAY` seconds (default 0.5, doubling).

## Events

Funding, releasing and refunding an escrow, and paying a payout, each write an event to the `outbox_events` table in the same transaction as the change. `bin/outbox_relay` (the `relay` compose service) polls unpublished rows in small batches with `FOR UPDATE SKIP LOCKED`, sends them to the SQS standard queue `seleto-ledger-events` and sets `published_at`. A failed send keeps the row, counts the attempt, records `last_error` and retries with exponential backoff (capped at 5 minutes). See [ADR 0003](docs/adr/0003-outbox-to-ledger.md).

Delivery is at-least-once: a relay that crashes between sending and marking a row sends it again. Consumers must dedupe by `eventId`.

Message body:

```json
{
  "eventId": "<uuid, the outbox row id>",
  "type": "escrow.funded",
  "occurredAt": "2026-12-02T13:00:00.000Z",
  "data": {
    "gigId": "1",
    "escrowId": "1",
    "companyId": "company-a",
    "profileId": "person-1",
    "amountCents": 900,
    "currency": "BRL"
  }
}
```

`type` is one of the following, all with the same `data` fields. SQS standard queues may reorder them.

| Type | Written when | Ledger debit | Ledger credit |
| --- | --- | --- | --- |
| `escrow.funded` | the PSP webhook funds the escrow | `psp_clearing` | `escrow:<gigId>` |
| `escrow.released` | the company releases | `escrow:<gigId>` | `candidate_payable:<profileId>` |
| `escrow.refunded` | the PSP webhook confirms the refund | `escrow:<gigId>` | `psp_clearing` |
| `payout.paid` | the PSP webhook confirms the payout | `candidate_payable:<profileId>` | `psp_clearing` |

One escrow never writes both `escrow.released` and `escrow.refunded`.
 `profileId` is the candidate whose bid was accepted. Every id is a string; `amountCents` is an integer.

## Demo

`scripts/demo.sh` builds and starts the stack, runs the whole flow (post gig, bid, accept, fund, wait for the webhook) and asserts the guards: a refresh token gets `401`, another company gets `404` on fund, a forged webhook gets `401`, and the PSP delivered at least 3 times while exactly one processed event and one funded escrow exist. It then releases the escrow (a second release gets `409`) and checks that the relay published both outbox events and that the queue holds exactly one message per `eventId`, which it drains. It then pays the candidate out and takes a second gig through dispute and refund. It needs Docker, `curl`, `jq` and `openssl`, tears the stack down at the end (`DEMO_KEEP=1` keeps it) and exits non-zero on any failed check.

## CI

GitHub Actions runs RuboCop, RSpec against a Postgres service, a production image build, the fake PSP's specs, and `scripts/demo.sh` on every push to `main` and every pull request. Dependabot updates GitHub Actions and Bundler weekly.

## Next

- **Arbitration.** A dispute ends only when one side concedes; there is no arbiter and no deadline.
- **Failed refunds and payouts.** The PSP contract has only success events. A refund or payout the PSP refuses or never confirms stays `refunding` or `pending`; there is no reconciliation job, and retrying is manual.
- **Partial refunds** and split releases.
- A real PSP, including the candidate's payout destination, which the fake one does not ask for.

## License

MIT
