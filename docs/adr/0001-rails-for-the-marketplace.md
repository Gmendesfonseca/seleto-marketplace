# 0001. Rails for the marketplace

Status: accepted

## Context

Seleto's identity, companies and persons live in `seleto-backend` (NestJS). The marketplace is a new bounded context: gigs, bids and, next, payments. It needs a relational model with transactional guarantees (accepting one bid and rejecting the rest must be atomic) and a fast path to a working vertical slice.

## Decision

- Build the marketplace as a Rails API-only monolith on Postgres. It is deliberately a classic monolith: one deployable, one database, conventional Rails structure. The intent is to keep it simple now and to strangle it into separate services later only if the domain pressure justifies it.
- Identity stays in `seleto-backend`. The marketplace has no users table and never issues tokens. It verifies the access JWT from `seleto-backend` and keeps the `companyId` and `profileId` strings as opaque foreign references.
- Tokens are verified with HS256 and a shared `JWT_SECRET`. Only `HS256` is accepted (so `alg: none` and other algorithms are rejected), `exp` is required, and `typ` must be `access` (refresh and untyped tokens are rejected). The app refuses to boot without `JWT_SECRET` outside the test environment.

## Company users versus candidates

Derived from how `seleto-backend` builds the token at sign-in (`src/domain/auth/auth.service.ts`, `signIn`, lines 52-68) and verifies it (`src/domain/auth/guard/auth.guard.ts`, lines 47-52):

- Payload carries `sub`, `profileId`, `companyId`, `typ` (`access` or `refresh`), plus `username`, `profile` and `config`.
- A company user (`user.type === COMPANY`) gets `companyId = company.id` and `profileId = company.id`.
- A person (`user.type === PERSON`) gets `companyId = null` and `profileId = person.id`.

So the rule here is: a token is a company user's when `companyId` is present and non-blank, and a candidate's when it is null or absent. Authorization uses nothing else from the token.

## Consequences

- Authorization is enforced from the verified token alone, and every gig and bid query for a company is scoped by `company_id`. Another company's gig answers `404`, not `403`, so existence does not leak.
- Accepting a bid runs in one transaction under a row lock on the gig, so concurrent accepts serialize and the second gets `409`.
- Known gap: the HS256 secret is shared between `seleto-backend` and this service. Anyone holding it can mint tokens for any company. Moving to asymmetric signing (RS256/EdDSA with a published public key) would remove the shared secret; this is not done here.
- Known gap: tokens are not revoked here, and a blocked user's valid token keeps working until it expires.
- Ids from the identity service are stored as strings so the marketplace does not depend on their format.
- Escrow and a fake payment provider are the next milestone step and are out of scope for this decision.
