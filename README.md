# seleto-marketplace

[![CI](https://github.com/Gmendesfonseca/seleto-marketplace/actions/workflows/ci.yml/badge.svg)](https://github.com/Gmendesfonseca/seleto-marketplace/actions/workflows/ci.yml)

Freelance gig marketplace for Seleto, built as a Rails API: companies post gigs, candidates bid, and the company accepts one bid.

## Where it fits

| Repo | Role |
| --- | --- |
| `seleto-backend` | Owns identity: sign-in, sign-up, and the JWTs this service verifies |
| `seleto-notifications` | Notification delivery |
| `seleto-mfe` | Front end |
| `seleto-marketplace` (this repo) | Gigs, bids, bid acceptance and escrow funding |

This service has no users table. It trusts the access token issued by `seleto-backend` and stores only the opaque `companyId` and `profileId` strings from it. See [ADR 0001](docs/adr/0001-rails-for-the-marketplace.md).

## Run with Docker

Everything runs in containers; no local Ruby is needed.

```sh
docker compose up app psp      # Postgres + API on http://127.0.0.1:3000, fake PSP on :4000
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

The production image is the default `docker build .` target and runs as a non-root user.

## Authentication

Send `Authorization: Bearer <access token>`. Tokens must be HS256, carry `exp`, `sub`, `profileId` and `typ: "access"`. Refresh tokens, untyped tokens, other algorithms (including `none`) and bad signatures get `401`.

A token with a non-null `companyId` belongs to a company user; a token with `companyId: null` belongs to a candidate.

## API

Errors are JSON: `{"error": "<code>"}` or `{"errors": {"<field>": [...]}}` for validation.

| Method and path | Who | Result |
| --- | --- | --- |
| `GET /health` | anyone | `200 {"status":"ok"}` |
| `POST /gigs` | company | `201` gig; `403` for candidates; `422` on invalid input |
| `GET /gigs` | any authenticated user | `200` open gigs, newest first |
| `POST /gigs/:gig_id/bids` | candidate | `201` bid; `404` unknown gig; `409` gig not open; `422` invalid or duplicate bid |
| `GET /gigs/:gig_id/bids` | owning company | `200` bids; `404` for any other company; `403` for candidates |
| `POST /gigs/:gig_id/bids/:id/accept` | owning company | `200` `{gig, bid}`; `404` for any other company; `409` if already awarded; `403` for candidates |
| `GET /gigs/:gig_id/escrow` | owning company | `200` escrow; `404` for any other company; `409` if the gig has no escrow yet; `403` for candidates |
| `POST /gigs/:gig_id/escrow/fund` | owning company | `201` escrow with its `psp_payment_id` on the first call, `200` with the same payment on repeats; `404` for any other company; `409` if not awarded; `502` if the PSP is down; `403` for candidates |
| `POST /webhooks/psp` | the PSP (HMAC, no JWT) | `200` processed, ignored or duplicate; `401` bad or missing signature; `400` stale timestamp or malformed event |

Accepting a bid marks the gig `awarded`, the bid `accepted` and the other bids `rejected` in one transaction under a row lock on the gig, so two concurrent accepts cannot both succeed. The same transaction creates the gig's `pending` escrow for the accepted amount, in integer cents.

## How payments work

After accept, the company funds the escrow through the payment provider (PSP). This repo ships a fake PSP in `psp/` so the whole flow runs locally; see [ADR 0002](docs/adr/0002-fake-psp-and-webhook-idempotency.md) for the reasoning.

```mermaid
sequenceDiagram
    participant C as Company
    participant M as Marketplace
    participant P as PSP
    C->>M: POST /gigs/:id/escrow/fund
    M->>P: POST /payments (Idempotency-Key: escrow-<id>)
    P-->>M: {id, status: pending}
    M-->>C: 201 escrow with psp_payment_id
    P->>M: POST /webhooks/psp payment.succeeded (signed)
    M->>M: verify signature and timestamp
    M->>M: store event id (unique), lock escrow, pending -> funded
    M-->>P: 200
    P->>M: same event again (retry or duplicate)
    M-->>P: 200, no change
```

- **Idempotent funding.** Funding twice returns the same payment; the PSP also receives an `Idempotency-Key`, so it never charges twice.
- **Signed webhooks.** The header is `Psp-Signature: t=<unix seconds>,v1=<hex>`, where `v1` is HMAC-SHA256 over `<t>.<raw body>` with `PSP_WEBHOOK_SECRET`. It is compared in constant time and a timestamp more than 5 minutes off is refused as a replay.
- **Duplicates are harmless.** Each event id is stored once (unique index); a repeat answers `200` and changes nothing. Two different events for the same payment still fund the escrow once, because the escrow is locked and checked.
- **Amount or currency mismatch** records the event as `rejected` and leaves the escrow `pending`.
- **Unknown payment** answers `200` and is logged, so the PSP stops retrying an event that can never match.

Fake PSP knobs (`psp` service environment): `PSP_DUPLICATE_DELIVERIES` (default 3, or `duplicate_deliveries` in the create request), `PSP_DELIVERY_DELAY` seconds (default 1), `PSP_MAX_ATTEMPTS` (default 5) and `PSP_RETRY_BASE_DELAY` seconds (default 0.5, doubling).

## Demo

`scripts/demo.sh` builds and starts the stack, runs the whole flow (post gig, bid, accept, fund, wait for the webhook) and asserts the guards: a refresh token gets `401`, another company gets `404` on fund, a forged webhook gets `401`, and the PSP delivered at least 3 times while exactly one processed event and one funded escrow exist. It needs Docker, `curl`, `jq` and `openssl`, tears the stack down at the end (`DEMO_KEEP=1` keeps it) and exits non-zero on any failed check.

## CI

GitHub Actions runs RuboCop, RSpec against a Postgres service, a production image build, the fake PSP's specs, and `scripts/demo.sh` on every push to `main` and every pull request. Dependabot updates GitHub Actions and Bundler weekly.

## Next

Releasing escrow to the candidate (payout) and a double-entry ledger are not built yet; escrow only goes from `pending` to `funded`.

## License

MIT
