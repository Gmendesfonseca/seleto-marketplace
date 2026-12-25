require "rails_helper"

RSpec.describe "POST /gigs/:gig_id/escrow/payout", type: :request do
  let(:escrow) { create_escrow("released") }
  let(:candidate) { candidate_headers(profile_id: "person-1") }

  before { allow(PspClient).to receive(:create_payout).and_return(PspClient::Payout.new("po_1", "pending")) }

  def payout(headers: candidate, gig_id: escrow.gig_id)
    post "/gigs/#{gig_id}/escrow/payout", headers: headers
  end

  it "creates a pending payout for a released escrow and asks the PSP" do
    payout

    record = Payout.sole
    expect(response).to have_http_status(:created)
    expect(response.parsed_body).to include("status" => "released", "payout_status" => "pending")
    expect(record).to have_attributes(escrow_id: escrow.id, amount_cents: 900, currency: "BRL", psp_payout_id: "po_1")
    expect(PspClient).to have_received(:create_payout).with(
      reference: record.id.to_s, amount_cents: 900, currency: "BRL", idempotency_key: record.psp_idempotency_key
    )
  end

  it "pays once: a repeat answers 200 without a second payout or PSP call" do
    payout
    payout

    expect(response).to have_http_status(:ok)
    expect(Payout.count).to eq(1)
    expect(PspClient).to have_received(:create_payout).once
  end

  it "keeps the payout when the PSP fails and reuses its idempotency key on retry" do
    allow(PspClient).to receive(:create_payout).and_raise(PspClient::Error)
    payout
    expect(response).to have_http_status(:bad_gateway)
    key = Payout.sole.psp_idempotency_key

    allow(PspClient).to receive(:create_payout).and_return(PspClient::Payout.new("po_1", "pending"))
    payout

    expect(response).to have_http_status(:created)
    expect(Payout.count).to eq(1)
    expect(PspClient).to have_received(:create_payout).with(hash_including(idempotency_key: key)).twice
  end

  %w[pending funded disputed refunding refunded].each do |status|
    it "answers 409 for a #{status} escrow" do
      other = create_escrow(status)

      payout(gig_id: other.gig_id)

      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body).to eq("error" => "escrow_not_released")
      expect(Payout.count).to eq(0)
    end
  end

  it "answers 403 to a company, 404 to another candidate and 401 without a token" do
    payout(headers: company_headers(company_id: "company-a"))
    expect(response).to have_http_status(:forbidden)

    payout(headers: candidate_headers(profile_id: "person-2"))
    expect(response).to have_http_status(:not_found)

    payout(headers: {})
    expect(response).to have_http_status(:unauthorized)
    expect(Payout.count).to eq(0)
  end
end

RSpec.describe "payout.succeeded webhook", type: :request do
  let(:escrow) { create_escrow("released") }
  let!(:payout) do
    escrow.create_payout!(amount_cents: 900, currency: "BRL", psp_idempotency_key: "key-1",
                          requested_at: Time.current, psp_payout_id: "po_1")
  end

  def deliver(id: "evt_1", **data)
    post_webhook(id: id, type: "payout.succeeded",
                 data: { payout_id: "po_1", reference: payout.id.to_s, amount_cents: 900, currency: "BRL" }.merge(data))
  end

  it "marks the payout paid and writes payout.paid once, however often it arrives" do
    OutboxEvent.delete_all

    deliver
    deliver
    deliver(id: "evt_2")

    expect(response.parsed_body).to eq("status" => "duplicate")
    expect(payout.reload).to be_paid
    expect(payout.paid_at).to be_present
    outbox = OutboxEvent.all.to_a
    expect(outbox.map(&:event_type)).to eq([ "payout.paid" ])
    expect(outbox.first.payload["data"]).to eq(
      "gigId" => escrow.gig_id.to_s, "escrowId" => escrow.id.to_s, "companyId" => "company-a",
      "profileId" => "person-1", "amountCents" => 900, "currency" => "BRL"
    )
  end

  it "stores the PSP payout id when the webhook arrives before the PSP answer was saved" do
    payout.update!(psp_payout_id: nil)

    deliver

    expect(payout.reload).to have_attributes(status: "paid", psp_payout_id: "po_1")
  end

  it "rejects an amount or currency mismatch" do
    deliver(amount_cents: 901)
    deliver(id: "evt_2", currency: "USD")

    expect(payout.reload).to be_pending
    expect(ProcessedWebhookEvent.pluck(:status)).to eq(%w[rejected rejected])
  end

  it "ignores an unknown reference or another payout id" do
    deliver(reference: "0")
    deliver(id: "evt_2", payout_id: "po_other")
    deliver(id: "evt_3", payout_id: nil)

    expect(payout.reload).to be_pending
    expect(ProcessedWebhookEvent.pluck(:detail)).to eq([ "unknown_payout" ] * 3)
  end
end
