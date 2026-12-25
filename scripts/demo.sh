#!/usr/bin/env bash
# End-to-end demo against the compose stack (app + psp + postgres + relay + floci):
# post a gig, bid, accept, fund the escrow, let the fake PSP deliver the signed webhook several
# times, release the escrow, then check the outbox relay delivered one message per event to the
# queue. It then pays the candidate out, and runs a second gig through dispute and refund.
# Exits non-zero when any assertion fails.
#   scripts/demo.sh               # builds, starts, runs, tears the stack down
#   DEMO_KEEP=1 scripts/demo.sh   # leaves the stack running afterwards
set -euo pipefail
cd "$(dirname "$0")/.."

export COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-seleto-mkt-demo}"
export LOCAL_UID="${LOCAL_UID:-$(id -u)}" LOCAL_GID="${LOCAL_GID:-$(id -g)}"
export APP_PORT="${APP_PORT:-3000}" PSP_PORT="${PSP_PORT:-4000}"
export JWT_SECRET="demo-jwt-signing-key" PSP_WEBHOOK_SECRET="demo-webhook-signing-key"
APP="http://127.0.0.1:${APP_PORT}"
PSP="http://127.0.0.1:${PSP_PORT}"
WORK="$(mktemp -d)"
FAILED=0
CHECKS=0

cleanup() {
  rm -rf "$WORK"
  if [ "${DEMO_KEEP:-0}" != "1" ]; then docker compose down -v --remove-orphans >/dev/null 2>&1 || true; fi
}
trap cleanup EXIT

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

mint_token() { # profileId companyId|null typ
  local company header payload signature
  if [ "$2" = null ]; then company=null; else company="\"$2\""; fi
  header="$(printf '%s' '{"alg":"HS256","typ":"JWT"}' | b64url)"
  payload="$(printf '{"sub":"user-%s","profileId":"%s","companyId":%s,"typ":"%s","exp":%s}' \
    "$1" "$1" "$company" "$3" "$(( $(date +%s) + 3600 ))" | b64url)"
  signature="$(printf '%s.%s' "$header" "$payload" | openssl dgst -sha256 -hmac "$JWT_SECRET" -binary | b64url)"
  printf '%s.%s.%s' "$header" "$payload" "$signature"
}

# api METHOD URL TOKEN [JSON_BODY] -> sets STATUS and BODY
api() {
  local args=(-s -o "$WORK/body" -w '%{http_code}' -X "$1" "$2" -H 'Content-Type: application/json')
  if [ -n "${3:-}" ]; then args+=(-H "Authorization: Bearer $3"); fi
  if [ -n "${4:-}" ]; then args+=(--data "$4"); fi
  STATUS="$(curl "${args[@]}")"
  BODY="$(cat "$WORK/body")"
}

check() { # description expected actual
  CHECKS=$((CHECKS + 1))
  if [ "$2" = "$3" ]; then
    printf 'ok   %s\n' "$1"
  else
    printf 'FAIL %s (expected %s, got %s)\n' "$1" "$2" "$3"
    FAILED=$((FAILED + 1))
  fi
}

check_at_least() { # description minimum actual
  CHECKS=$((CHECKS + 1))
  if [ "$3" -ge "$2" ]; then
    printf 'ok   %s (%s)\n' "$1" "$3"
  else
    printf 'FAIL %s (expected >= %s, got %s)\n' "$1" "$2" "$3"
    FAILED=$((FAILED + 1))
  fi
}

wait_for() { # seconds command...
  local deadline=$(( $(date +%s) + $1 ))
  shift
  until "$@"; do
    [ "$(date +%s)" -lt "$deadline" ] || return 1
    sleep 1
  done
}

echo "== starting the stack (project ${COMPOSE_PROJECT_NAME}, app :${APP_PORT}, psp :${PSP_PORT})"
docker compose up -d --build --wait --wait-timeout 240 app psp relay

COMPANY_A="$(mint_token company-a company-a access)"
COMPANY_B="$(mint_token company-b company-b access)"
CANDIDATE="$(mint_token person-1 null access)"
REFRESH="$(mint_token company-a company-a refresh)"

echo "== marketplace flow"
api POST "$APP/gigs" "$COMPANY_A" '{"title":"Landing page","description":"Build it","budget_cents":1000}'
check "company A posts a gig" 201 "$STATUS"
GIG_ID="$(jq -r .id <<<"$BODY")"

api POST "$APP/gigs/$GIG_ID/bids" "$CANDIDATE" '{"amount_cents":900,"message":"I can do it"}'
check "candidate bids" 201 "$STATUS"
BID_ID="$(jq -r .id <<<"$BODY")"

api POST "$APP/gigs/$GIG_ID/bids/$BID_ID/accept" "$COMPANY_A"
check "company A accepts the bid" 200 "$STATUS"

api GET "$APP/gigs/$GIG_ID/escrow" "$COMPANY_A"
check "a pending escrow exists for the accepted amount" "pending:900" "$(jq -r '"\(.status):\(.amount_cents)"' <<<"$BODY")"

api POST "$APP/gigs/$GIG_ID/escrow/release" "$COMPANY_A"
check "a pending escrow cannot be released" "409:escrow_not_funded" "$STATUS:$(jq -r .error <<<"$BODY")"

echo "== guards"
api POST "$APP/gigs" "$REFRESH" '{"title":"x","description":"x","budget_cents":1}'
check "a refresh token is refused" 401 "$STATUS"

api POST "$APP/gigs/$GIG_ID/escrow/fund" "$COMPANY_B"
check "company B cannot fund company A's escrow" 404 "$STATUS"

api POST "$APP/gigs/$GIG_ID/escrow/fund" "$CANDIDATE"
check "a candidate cannot fund" 403 "$STATUS"

FORGED_BODY='{"id":"evt_forged","type":"payment.succeeded","data":{"payment_id":"pay_x","reference":"1","amount_cents":900,"currency":"BRL"}}'
FORGED_SIGNATURE="$(printf '0%.0s' {1..64})"
STATUS="$(curl -s -o /dev/null -w '%{http_code}' -X POST "$APP/webhooks/psp" -H 'Content-Type: application/json' \
  -H "Psp-Signature: t=$(date +%s),v1=$FORGED_SIGNATURE" --data "$FORGED_BODY")"
check "a forged webhook is refused" 401 "$STATUS"

echo "== funding through the fake PSP"
api POST "$APP/gigs/$GIG_ID/escrow/fund" "$COMPANY_A"
check "company A funds the escrow" 201 "$STATUS"
PAYMENT_ID="$(jq -r .psp_payment_id <<<"$BODY")"
api POST "$APP/gigs/$GIG_ID/escrow/fund" "$COMPANY_A"
check "funding twice returns the same payment" "200:$PAYMENT_ID" "$STATUS:$(jq -r .psp_payment_id <<<"$BODY")"

escrow_funded() {
  api GET "$APP/gigs/$GIG_ID/escrow" "$COMPANY_A"
  [ "$(jq -r .status <<<"$BODY")" = funded ]
}
wait_for 60 escrow_funded || true
check "the escrow becomes funded" funded "$(jq -r .status <<<"$BODY")"

psp_deliveries() { curl -s "$PSP/payments/$PAYMENT_ID" | jq -r .deliveries; }
duplicates_arrived() { [ "$(psp_deliveries)" -ge 3 ]; }
wait_for 30 duplicates_arrived || true
check_at_least "the PSP delivered the event at least 3 times" 3 "$(psp_deliveries)"

sql() { docker compose exec -T db psql -U postgres -d seleto_marketplace_development -tAc "$1"; }
check "exactly one processed success event for the payment" 1 \
  "$(sql "SELECT count(*) FROM processed_webhook_events WHERE psp_payment_id = '$PAYMENT_ID' AND status = 'processed'")"
check "the duplicates left no extra rows" 1 \
  "$(sql "SELECT count(*) FROM processed_webhook_events WHERE psp_payment_id = '$PAYMENT_ID'")"
check "exactly one funded escrow for the gig" 1 \
  "$(sql "SELECT count(*) FROM escrows WHERE gig_id = $GIG_ID AND status = 'funded'")"

echo "== release"
api POST "$APP/gigs/$GIG_ID/escrow/release" "$COMPANY_B"
check "company B cannot release company A's escrow" 404 "$STATUS"

api POST "$APP/gigs/$GIG_ID/escrow/release" "$CANDIDATE"
check "a candidate cannot release" 403 "$STATUS"

api POST "$APP/gigs/$GIG_ID/escrow/release" "$COMPANY_A"
check "company A releases the funded escrow" "200:released" "$STATUS:$(jq -r .status <<<"$BODY")"

api POST "$APP/gigs/$GIG_ID/escrow/release" "$COMPANY_A"
check "a second release is refused" "409:already_released" "$STATUS:$(jq -r .error <<<"$BODY")"

echo "== outbox and queue"
outbox_sql() { sql "SELECT $1 FROM outbox_events WHERE payload->'data'->>'gigId' = '$GIG_ID'"; }
check "the funding and the release each wrote one outbox event" "escrow.funded,escrow.released" \
  "$(outbox_sql "string_agg(event_type, ',' ORDER BY occurred_at)")"

both_published() { [ "$(outbox_sql "count(*) FILTER (WHERE published_at IS NOT NULL)")" = 2 ]; }
wait_for 60 both_published || true
check "the relay published both events" 2 "$(outbox_sql "count(*) FILTER (WHERE published_at IS NOT NULL)")"

aws_sqs() {
  docker compose run --rm --no-deps -T --entrypoint aws queue-init --endpoint-url http://floci:4566 sqs "$@" </dev/null
}
QUEUE_URL="$(aws_sqs get-queue-url --queue-name seleto-ledger-events --query QueueUrl --output text)"
MESSAGES="$WORK/messages.ndjson"
: >"$MESSAGES"

drain_queue() { # appends the message bodies to $MESSAGES and deletes what it read
  local out message
  out="$(aws_sqs receive-message --queue-url "$QUEUE_URL" --max-number-of-messages 10 \
    --wait-time-seconds 2 --visibility-timeout 120 --output json)" || return 1
  [ -n "$out" ] || return 0
  while IFS= read -r message; do
    jq -r .Body <<<"$message" >>"$MESSAGES"
    aws_sqs delete-message --queue-url "$QUEUE_URL" --receipt-handle "$(jq -r .ReceiptHandle <<<"$message")" >/dev/null
  done < <(jq -c '.Messages[]' <<<"$out")
}
both_queued() { drain_queue && [ "$(jq -s 'length' "$MESSAGES")" -ge 2 ]; }
wait_for 90 both_queued || true
drain_queue

queued() { jq -s -r "$1" "$MESSAGES"; }
check "exactly two messages were queued" 2 "$(queued 'length')"
check "there is one message per eventId" 2 "$(queued '[.[].eventId] | unique | length')"
check "the queued eventIds are the outbox row ids" "$(outbox_sql "string_agg(id::text, ',' ORDER BY id)")" \
  "$(queued '[.[].eventId] | sort | join(",")')"
check "the funded message carries the contract fields" "escrow.funded:company-a:person-1:900:BRL" \
  "$(queued '.[] | select(.type == "escrow.funded") | "\(.type):\(.data.companyId):\(.data.profileId):\(.data.amountCents):\(.data.currency)"')"
check "the released message carries the same gig and escrow" "1" \
  "$(queued '[.[] | [.data.gigId, .data.escrowId]] | unique | length')"

echo "== payout"
api POST "$APP/gigs/$GIG_ID/escrow/payout" "$COMPANY_A"
check "a company cannot ask for the payout" 403 "$STATUS"
api POST "$APP/gigs/$GIG_ID/escrow/payout" "$CANDIDATE"
check "the candidate asks for the payout" "201:pending" "$STATUS:$(jq -r .payout_status <<<"$BODY")"

escrow_is() { # gigId field value
  api GET "$APP/gigs/$1/escrow" "$COMPANY_A"
  [ "$(jq -r ".$2" <<<"$BODY")" = "$3" ]
}
wait_for 60 escrow_is "$GIG_ID" payout_status paid || true
check "the payout becomes paid" paid "$(jq -r .payout_status <<<"$BODY")"

echo "== dispute and refund"
api POST "$APP/gigs" "$COMPANY_A" '{"title":"Logo","description":"Draw it","budget_cents":500}'
REFUND_GIG_ID="$(jq -r .id <<<"$BODY")"
api POST "$APP/gigs/$REFUND_GIG_ID/bids" "$CANDIDATE" '{"amount_cents":500,"message":"I can do it"}'
api POST "$APP/gigs/$REFUND_GIG_ID/bids/$(jq -r .id <<<"$BODY")/accept" "$COMPANY_A"
api POST "$APP/gigs/$REFUND_GIG_ID/escrow/fund" "$COMPANY_A"
check "a second escrow is funded on request" 201 "$STATUS"
wait_for 60 escrow_is "$REFUND_GIG_ID" status funded || true

api POST "$APP/gigs/$REFUND_GIG_ID/escrow/dispute" "$COMPANY_A" '{"reason":"Not delivered"}'
check "company A disputes it" "200:disputed:company" "$STATUS:$(jq -r '"\(.status):\(.disputed_by)"' <<<"$BODY")"
api POST "$APP/gigs/$REFUND_GIG_ID/escrow/refund" "$COMPANY_A"
check "the company cannot refund itself" 403 "$STATUS"
api POST "$APP/gigs/$REFUND_GIG_ID/escrow/refund" "$CANDIDATE"
check "the candidate agrees to refund" "201:refunding" "$STATUS:$(jq -r .status <<<"$BODY")"
api POST "$APP/gigs/$REFUND_GIG_ID/escrow/release" "$COMPANY_A"
check "a refunding escrow cannot be released" 409 "$STATUS"
wait_for 60 escrow_is "$REFUND_GIG_ID" status refunded || true
check "the escrow becomes refunded" refunded "$(jq -r .status <<<"$BODY")"

# The funded and released events of the first gig were drained above.
later_queued() { drain_queue && [ "$(jq -s 'length' "$MESSAGES")" -ge 5 ]; }
wait_for 90 later_queued || true
drain_queue
check "the payout and the second gig queued one message each per event" \
  "escrow.funded,escrow.funded,escrow.refunded,escrow.released,payout.paid" "$(queued '[.[].type] | sort | join(",")')"

echo "== summary"
printf 'gig %s, bid %s, payment %s\n' "$GIG_ID" "$BID_ID" "$PAYMENT_ID"
printf 'PSP deliveries %s\n' "$(psp_deliveries)"
printf '%s checks, %s failed\n' "$CHECKS" "$FAILED"
[ "$FAILED" -eq 0 ]
