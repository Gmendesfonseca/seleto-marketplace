require "rails_helper"

RSpec.describe "POST /gigs/:gig_id/escrow/refund", type: :request do
  let(:escrow) { create_escrow("funded") }
  let(:candidate) { candidate_headers(profile_id: "person-1") }

  before { allow(PspClient).to receive(:create_refund).and_return(PspClient::Refund.new("re_1", "pending")) }

  def refund(headers: candidate, gig_id: escrow.gig_id)
    post "/gigs/#{gig_id}/escrow/refund", headers: headers
  end

  %w[funded disputed].each do |status|
    it "asks the PSP to refund a #{status} escrow and moves it to refunding" do
      other = create_escrow(status)

      refund(gig_id: other.gig_id)

      expect(response).to have_http_status(:created)
      expect(response.parsed_body).to include("status" => "refunding")
      expect(PspClient).to have_received(:create_refund).with(
        payment_id: other.psp_payment_id, amount_cents: 900, currency: "BRL",
        idempotency_key: other.reload.refund_idempotency_key
      )
      expect(other).to have_attributes(psp_refund_id: "re_1")
      expect(OutboxEvent.count).to eq(0)
    end
  end

  it "asks once: a repeat answers 200 without a second PSP call" do
    refund
    refund

    expect(response).to have_http_status(:ok)
    expect(PspClient).to have_received(:create_refund).once
  end

  it "stays refunding when the PSP fails and reuses the idempotency key on retry" do
    allow(PspClient).to receive(:create_refund).and_raise(PspClient::Error)
    refund
    expect(response).to have_http_status(:bad_gateway)
    key = escrow.reload.refund_idempotency_key
    expect(key).to be_present
    expect(escrow).to be_refunding

    allow(PspClient).to receive(:create_refund).and_return(PspClient::Refund.new("re_1", "pending"))
    refund

    expect(response).to have_http_status(:created)
    expect(PspClient).to have_received(:create_refund).with(hash_including(idempotency_key: key)).twice
  end

  it "answers 403 to a company, 404 to another candidate and 401 without a token" do
    refund(headers: company_headers(company_id: "company-a"))
    expect(response).to have_http_status(:forbidden)

    refund(headers: candidate_headers(profile_id: "person-2"))
    expect(response).to have_http_status(:not_found)

    refund(headers: {})
    expect(response).to have_http_status(:unauthorized)
    expect(escrow.reload).to be_funded
    expect(PspClient).not_to have_received(:create_refund)
  end

  { "pending" => "escrow_not_funded", "released" => "already_released", "refunded" => "already_refunded" }.each do |status, error|
    it "answers 409 #{error} for a #{status} escrow" do
      other = create_escrow(status)

      refund(gig_id: other.gig_id)

      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body).to eq("error" => error)
      expect(PspClient).not_to have_received(:create_refund)
    end
  end

  it "refuses the company's release once a refund is in progress" do
    refund

    post "/gigs/#{escrow.gig_id}/escrow/release", headers: company_headers(company_id: "company-a")

    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to eq("error" => "refund_in_progress")
    expect(OutboxEvent.count).to eq(0)
  end
end

RSpec.describe "refund.succeeded webhook", type: :request do
  let(:escrow) { create_escrow("refunding").tap { |e| e.attach_refund!("re_1") } }

  def deliver(id: "evt_1", **data)
    post_webhook(id: id, type: "refund.succeeded",
                 data: { refund_id: "re_1", payment_id: escrow.psp_payment_id, amount_cents: 900, currency: "BRL" }.merge(data))
  end

  it "marks the escrow refunded and writes escrow.refunded once, however often it arrives" do
    deliver
    deliver
    deliver(id: "evt_2")

    expect(response.parsed_body).to eq("status" => "duplicate")
    expect(escrow.reload).to be_refunded
    expect(escrow.refunded_at).to be_present
    outbox = OutboxEvent.all.to_a
    expect(outbox.map(&:event_type)).to eq([ "escrow.refunded" ])
    expect(outbox.first.payload["data"]).to eq(
      "gigId" => escrow.gig_id.to_s, "escrowId" => escrow.id.to_s, "companyId" => "company-a",
      "profileId" => "person-1", "amountCents" => 900, "currency" => "BRL"
    )
  end

  it "stores the refund id when the webhook arrives before the PSP answer was saved" do
    early = create_escrow("refunding")

    deliver(payment_id: early.psp_payment_id, refund_id: "re_early")

    expect(early.reload).to have_attributes(status: "refunded", psp_refund_id: "re_early")
  end

  it "rejects an amount or currency mismatch" do
    deliver(amount_cents: 899)
    deliver(id: "evt_2", currency: "USD")

    expect(escrow.reload).to be_refunding
    expect(ProcessedWebhookEvent.pluck(:status)).to eq(%w[rejected rejected])
    expect(OutboxEvent.count).to eq(0)
  end

  it "ignores a refund nobody asked for, another refund id and an unknown payment" do
    funded = create_escrow("funded")

    deliver(payment_id: funded.psp_payment_id)
    deliver(id: "evt_2", refund_id: "re_other")
    deliver(id: "evt_3", payment_id: "pay_nope")
    deliver(id: "evt_4", payment_id: nil)

    expect(funded.reload).to be_funded
    expect(escrow.reload).to be_refunding
    expect(ProcessedWebhookEvent.pluck(:detail)).to eq([ "unknown_refund" ] * 4)
    expect(OutboxEvent.count).to eq(0)
  end

  it "does not let a late payment success move an escrow that is past funded" do
    %w[disputed refunding refunded].each_with_index do |status, index|
      other = create_escrow(status)
      post_webhook(id: "evt_late_#{index}", type: "payment.succeeded",
                   data: { payment_id: other.psp_payment_id, reference: other.id.to_s, amount_cents: 900, currency: "BRL" })

      expect(response.parsed_body).to eq("status" => "duplicate")
      expect(other.reload.status).to eq(status)
    end
  end
end
