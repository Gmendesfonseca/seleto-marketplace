# seleto-marketplace

[![CI](https://github.com/Gmendesfonseca/seleto-marketplace/actions/workflows/ci.yml/badge.svg)](https://github.com/Gmendesfonseca/seleto-marketplace/actions/workflows/ci.yml)

Freelance gig marketplace for Seleto, built as a Rails API: companies post gigs, candidates bid, and the company accepts one bid.

## Where it fits

| Repo | Role |
| --- | --- |
| `seleto-backend` | Owns identity: sign-in, sign-up, and the JWTs this service verifies |
| `seleto-notifications` | Notification delivery |
| `seleto-mfe` | Front end |
| `seleto-marketplace` (this repo) | Gigs, bids and bid acceptance |

This service has no users table. It trusts the access token issued by `seleto-backend` and stores only the opaque `companyId` and `profileId` strings from it. See [ADR 0001](docs/adr/0001-rails-for-the-marketplace.md).

## Run with Docker

Everything runs in containers; no local Ruby is needed.

```sh
docker compose up app          # Postgres + API on http://127.0.0.1:3000
curl http://127.0.0.1:3000/health

scripts/rails.sh bash -c 'RAILS_ENV=test bin/rails db:prepare && bundle exec rspec'  # tests (Postgres starts alongside)
scripts/rails.sh bundle exec rubocop  # lint
scripts/rails.sh bin/rails db:migrate # any other command
```

Set `APP_PORT` to publish on another host port. `docker compose down -v` removes the containers and the database volume.

Configuration:

| Variable | Purpose |
| --- | --- |
| `JWT_SECRET` | HS256 secret shared with `seleto-backend`. Required outside the test environment; the app refuses to boot without it. |
| `DB_HOST`, `DB_USER`, `DB_PASSWORD` | Postgres connection |
| `SECRET_KEY_BASE` | Required in production |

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

Accepting a bid marks the gig `awarded`, the bid `accepted` and the other bids `rejected` in one transaction under a row lock on the gig, so two concurrent accepts cannot both succeed.

## CI

GitHub Actions runs RuboCop, RSpec against a Postgres service, and a production image build on every push to `main` and every pull request. Dependabot updates GitHub Actions and Bundler weekly.

## Next

Escrow and a fake payment provider are the next milestone step.

## License

MIT
