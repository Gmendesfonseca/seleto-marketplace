require "rails_helper"

RSpec.describe "POST /webhooks/psp", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:secret) { Rails.configuration.x.psp_webhook_secret }
  let(:gig) { create_gig(company_id: "company-a", status: "awarded") }
  let!(:escrow) { Escrow.create!(gig: gig, amount_cents: 900, currency: "BRL", psp_payment_id: "pay_1") }

  before { create_bid(gig, profile_id: "person-1", status: "accepted") }

  def event(id: "evt_1", type: "payment.succeeded", **data)
    { id: id, type: type,
      data: { payment_id: "pay_1", reference: escrow.id.to_s, amount_cents: 900, currency: "BRL" }.merge(data) }
  end

  def deliver(payload, timestamp: Time.current.to_i, signature: nil, header: nil)
    body = payload.is_a?(String) ? payload : payload.to_json
    signature ||= PspSignature.sign(secret, timestamp, body)
    headers = { "Content-Type" => "application/json" }
    headers["Psp-Signature"] = header || "t=#{timestamp},v1=#{signature}"
    post "/webhooks/psp", params: body, headers: headers
  end

  it "funds the escrow on a valid payment.succeeded, without a JWT" do
    deliver(event)

    expect(response).to have_http_status(:ok)
    expect(escrow.reload).to be_funded
    expect(escrow.funded_at).to be_present
    expect(ProcessedWebhookEvent.pluck(:event_id, :status)).to eq([ [ "evt_1", "processed" ] ])
  end

  context "when the payment id is not stored yet" do
    before { escrow.update!(psp_payment_id: nil) }

    it "funds an escrow whose funding was requested and stores the payment id from the event" do
      escrow.update!(psp_idempotency_key: "key-1", funding_requested_at: Time.current)

      deliver(event)

      expect(escrow.reload).to be_funded
      expect(escrow.psp_payment_id).to eq("pay_1")
      expect(ProcessedWebhookEvent.pluck(:status)).to eq([ "processed" ])
    end

    it "ignores an escrow nobody asked to fund" do
      deliver(event)

      expect(escrow.reload).to be_pending
      expect(escrow.psp_payment_id).to be_nil
      expect(ProcessedWebhookEvent.pluck(:detail)).to eq([ "unknown_payment" ])
    end
  end

  it "writes one escrow.funded outbox event in the funding transaction" do
    deliver(event)

    outbox = OutboxEvent.all.to_a
    expect(outbox.size).to eq(1)
    expect(outbox.first.event_type).to eq("escrow.funded")
    expect(outbox.first.payload["data"]).to eq(
      "gigId" => gig.id.to_s, "escrowId" => escrow.id.to_s, "companyId" => "company-a",
      "profileId" => "person-1", "amountCents" => 900, "currency" => "BRL"
    )
    expect(outbox.first.payload["eventId"]).to eq(outbox.first.id)
  end

  it "writes no outbox event for duplicates, mismatches, unknown payments or other event types" do
    deliver(event)
    deliver(event)
    deliver(event(id: "evt_2"))
    OutboxEvent.delete_all
    escrow.update_columns(status: "pending", funded_at: nil)
    deliver(event(id: "evt_3", amount_cents: 1))
    deliver(event(id: "evt_4", payment_id: "pay_nope"))
    deliver(event(id: "evt_5", type: "payment.failed"))

    expect(OutboxEvent.count).to eq(0)
  end

  it "funds exactly once when the same event arrives three times" do
    3.times { deliver(event) }

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq("status" => "duplicate")
    expect(escrow.reload).to be_funded
    expect(ProcessedWebhookEvent.where(event_id: "evt_1").count).to eq(1)
    expect(ProcessedWebhookEvent.where(status: "processed").count).to eq(1)
  end

  it "does not move funded_at on a redelivery" do
    deliver(event)
    funded_at = escrow.reload.funded_at

    travel_to(1.minute.from_now) { deliver(event) }

    expect(escrow.reload.funded_at).to eq(funded_at)
  end

  it "funds once when two different event ids carry the same payment" do
    deliver(event(id: "evt_1"))
    deliver(event(id: "evt_2"))

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq("status" => "duplicate")
    expect(escrow.reload).to be_funded
    expect(ProcessedWebhookEvent.order(:id).pluck(:event_id, :status, :detail))
      .to eq([ [ "evt_1", "processed", nil ], [ "evt_2", "processed", "already_funded" ] ])
  end

  it "leaves a released escrow alone when a new success event arrives for it" do
    escrow.mark_funded!
    escrow.release!
    before = escrow.reload.attributes

    deliver(event(id: "evt_late"))

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq("status" => "duplicate")
    expect(escrow.reload.attributes).to eq(before)
    expect(OutboxEvent.count).to eq(0)
    expect(ProcessedWebhookEvent.pluck(:event_id, :status, :detail))
      .to eq([ [ "evt_late", "processed", "already_released" ] ])
  end

  it "answers 401 to a forged signature and changes nothing" do
    deliver(event, signature: "0" * 64)

    expect(response).to have_http_status(:unauthorized)
    expect(escrow.reload).to be_pending
    expect(ProcessedWebhookEvent.count).to eq(0)
  end

  it "answers 401 to a body signed with another secret" do
    body = event.to_json
    deliver(body, signature: PspSignature.sign("not-the-secret", Time.current.to_i, body))

    expect(response).to have_http_status(:unauthorized)
    expect(escrow.reload).to be_pending
  end

  it "answers 401 when the body was altered after signing" do
    timestamp = Time.current.to_i
    signature = PspSignature.sign(secret, timestamp, event.to_json)
    deliver(event(amount_cents: 1), timestamp: timestamp, signature: signature)

    expect(response).to have_http_status(:unauthorized)
  end

  it "answers 401 without a signature header" do
    post "/webhooks/psp", params: event.to_json, headers: { "Content-Type" => "application/json" }

    expect(response).to have_http_status(:unauthorized)
    expect(escrow.reload).to be_pending
  end

  it "answers 400 to a validly signed but stale timestamp (replay)" do
    deliver(event, timestamp: 6.minutes.ago.to_i)

    expect(response).to have_http_status(:bad_request)
    expect(escrow.reload).to be_pending
    expect(ProcessedWebhookEvent.count).to eq(0)
  end

  it "keeps the escrow pending and records the event as rejected on an amount mismatch" do
    deliver(event(amount_cents: 899))

    expect(response).to have_http_status(:ok)
    expect(escrow.reload).to be_pending
    expect(ProcessedWebhookEvent.pluck(:status, :detail)).to eq([ [ "rejected", "amount_or_currency_mismatch" ] ])
  end

  it "keeps the escrow pending on a currency mismatch" do
    deliver(event(currency: "USD"))

    expect(escrow.reload).to be_pending
    expect(ProcessedWebhookEvent.pluck(:status)).to eq([ "rejected" ])
  end

  it "answers 200 and logs an unknown payment, funding nothing" do
    allow(Rails.logger).to receive(:warn)

    deliver(event(payment_id: "pay_nope"))

    expect(response).to have_http_status(:ok)
    expect(escrow.reload).to be_pending
    expect(ProcessedWebhookEvent.pluck(:status, :detail)).to eq([ [ "ignored", "unknown_payment" ] ])
    expect(Rails.logger).to have_received(:warn).with(/unknown payment "pay_nope"/)
  end

  it "answers 200 and funds nothing for a reference that matches no escrow" do
    deliver(event(reference: "0"))

    expect(response).to have_http_status(:ok)
    expect(ProcessedWebhookEvent.pluck(:detail)).to eq([ "unknown_payment" ])
  end

  it "ignores event types it does not handle" do
    deliver(event(type: "payment.failed"))

    expect(response).to have_http_status(:ok)
    expect(escrow.reload).to be_pending
    expect(ProcessedWebhookEvent.pluck(:detail)).to eq([ "unsupported_event_type" ])
  end

  it "answers 400 to a signed body that is not a JSON event" do
    deliver("not json")
    expect(response).to have_http_status(:bad_request)

    deliver({ type: "payment.succeeded" })
    expect(response).to have_http_status(:bad_request)
  end

  it "rolls the event back when funding fails, so the PSP retry is processed" do
    allow_any_instance_of(Escrow).to receive(:mark_funded!).and_raise(ActiveRecord::StatementInvalid)

    expect { deliver(event) }.to raise_error(ActiveRecord::StatementInvalid)
    expect(ProcessedWebhookEvent.count).to eq(0)
    expect(OutboxEvent.count).to eq(0)
  end

  it "locks the escrow row before changing it" do
    statements = []
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| statements << payload[:sql] }

    deliver(event)

    ActiveSupport::Notifications.unsubscribe(subscriber)
    expect(statements).to include(a_string_matching(/FROM "escrows".*FOR UPDATE/m))
  end
end
