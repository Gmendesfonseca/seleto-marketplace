require "rails_helper"

# These examples commit real rows so a second database connection can observe row locks;
# the transactional wrapper would hide them. Tables are emptied around each example.
RSpec.describe "funding without holding the escrow lock", type: :request do
  self.use_transactional_tests = false

  let(:secret) { Rails.configuration.x.psp_webhook_secret }
  let(:owner) { company_headers(company_id: "company-a") }
  let(:gig) { create_gig(company_id: "company-a", status: "awarded") }
  let(:escrow) { Escrow.create!(gig: gig, amount_cents: 900, currency: "BRL") }

  def purge
    [ OutboxEvent, ProcessedWebhookEvent, Escrow, Bid, Gig ].each(&:delete_all)
  end

  before do
    purge
    create_bid(gig, profile_id: "person-1", status: "accepted")
    escrow
  end

  after { purge }

  def fund(session = self)
    session.post "/gigs/#{gig.id}/escrow/fund", headers: owner
  end

  def webhook_event(payment_id: "pay_1")
    { id: "evt_1", type: "payment.succeeded",
      data: { payment_id: payment_id, reference: escrow.id.to_s, amount_cents: 900, currency: "BRL" } }
  end

  def deliver_webhook(session, event)
    body = event.to_json
    session.post "/webhooks/psp", params: body, headers: {
      "Content-Type" => "application/json",
      "Psp-Signature" => "t=#{Time.current.to_i},v1=#{PspSignature.sign(secret, Time.current.to_i, body)}"
    }
  end

  def lockable_from_another_connection?
    Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do |connection|
        connection.transaction { connection.execute("SELECT id FROM escrows WHERE id = #{escrow.id} FOR UPDATE NOWAIT") }
        true
      rescue ActiveRecord::LockWaitTimeout
        false
      end
    end.value
  end

  it "holds no row lock on the escrow while the PSP client runs" do
    probes = []
    allow(PspClient).to receive(:create_payment) do
      probes << lockable_from_another_connection?
      PspClient::Payment.new("pay_1", "pending")
    end

    fund

    expect(response).to have_http_status(:created)
    expect(probes).to eq([ true ])
  end

  it "funds once when the webhook arrives before the payment id is stored" do
    allow(PspClient).to receive(:create_payment) do
      deliver_webhook(open_session, webhook_event)
      PspClient::Payment.new("pay_1", "pending")
    end

    fund

    expect(response).to have_http_status(:created)
    expect(response.parsed_body).to include("status" => "funded", "psp_payment_id" => "pay_1")
    expect(escrow.reload).to be_funded
    expect(ProcessedWebhookEvent.pluck(:status)).to eq([ "processed" ])
    expect(OutboxEvent.pluck(:event_type)).to eq([ "escrow.funded" ])
  end

  it "creates one PSP payment when a second fund call lands while the first is waiting on the PSP" do
    payments = {}
    allow(PspClient).to receive(:create_payment) do |idempotency_key:, **|
      second_call_status = nil
      unless payments.key?(:nested)
        payments[:nested] = true
        session = open_session
        fund(session)
        second_call_status = session.response.status
      end
      payments[:second_call_status] ||= second_call_status
      payments[idempotency_key] ||= PspClient::Payment.new("pay_#{payments.keys.grep(String).size + 1}", "pending")
    end

    fund

    expect(payments.keys.grep(String).size).to eq(1)
    expect(escrow.reload.psp_payment_id).to eq("pay_1")
    expect(response.parsed_body).to include("psp_payment_id" => "pay_1")
  end
end
