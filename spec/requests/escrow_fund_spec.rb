require "rails_helper"

RSpec.describe "POST /gigs/:gig_id/escrow/fund", type: :request do
  let(:gig) { create_gig(company_id: "company-a") }
  let(:escrow) { Escrow.create!(gig: gig, amount_cents: 900, currency: "BRL") }
  let(:owner) { company_headers(company_id: "company-a") }

  before do
    gig.update!(status: "awarded")
    escrow
    allow(PspClient).to receive(:create_payment).and_return(PspClient::Payment.new("pay_1", "pending"))
  end

  def fund(headers: owner, gig_id: gig.id)
    post "/gigs/#{gig_id}/escrow/fund", headers: headers
  end

  it "asks the PSP for a payment and stores its id" do
    fund

    expect(response).to have_http_status(:created)
    expect(response.parsed_body).to include("id" => escrow.id, "status" => "pending", "psp_payment_id" => "pay_1")
    expect(escrow.reload.psp_payment_id).to eq("pay_1")
    expect(PspClient).to have_received(:create_payment).with(
      amount_cents: 900, currency: "BRL", reference: escrow.id.to_s,
      callback_url: Rails.configuration.x.psp_callback_url, idempotency_key: escrow.psp_idempotency_key
    )
    expect(escrow.psp_idempotency_key).to be_present
    expect(escrow.funding_requested_at).to be_present
  end

  it "reuses the stored idempotency key when a failed attempt is retried" do
    allow(PspClient).to receive(:create_payment).and_raise(PspClient::Error)
    fund
    key = escrow.reload.psp_idempotency_key

    allow(PspClient).to receive(:create_payment).and_return(PspClient::Payment.new("pay_1", "pending"))
    fund

    expect(key).to be_present
    expect(PspClient).to have_received(:create_payment).with(hash_including(idempotency_key: key)).twice
  end

  it "returns the same payment on a second call without a second PSP charge" do
    fund
    fund

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include("psp_payment_id" => "pay_1")
    expect(PspClient).to have_received(:create_payment).once
  end

  it "answers 200 and calls no PSP for an escrow that is already funded" do
    escrow.update!(psp_payment_id: "pay_1")
    escrow.mark_funded!

    fund

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include("status" => "funded")
    expect(PspClient).not_to have_received(:create_payment)
  end

  it "answers 404 to another company and never calls the PSP" do
    fund(headers: company_headers(company_id: "company-b"))

    expect(response).to have_http_status(:not_found)
    expect(PspClient).not_to have_received(:create_payment)
    expect(escrow.reload.psp_payment_id).to be_nil
  end

  it "answers 403 to a candidate" do
    fund(headers: candidate_headers(profile_id: "person-1"))

    expect(response).to have_http_status(:forbidden)
    expect(PspClient).not_to have_received(:create_payment)
  end

  it "answers 401 without a token" do
    fund(headers: {})

    expect(response).to have_http_status(:unauthorized)
  end

  it "answers 409 for a gig that is not awarded" do
    open_gig = create_gig(company_id: "company-a")

    fund(gig_id: open_gig.id)

    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to eq("error" => "gig_not_awarded")
  end

  it "answers 502 and stores nothing when the PSP fails, then succeeds on retry" do
    allow(PspClient).to receive(:create_payment).and_raise(PspClient::Error)
    fund

    expect(response).to have_http_status(:bad_gateway)
    expect(escrow.reload.psp_payment_id).to be_nil

    allow(PspClient).to receive(:create_payment).and_return(PspClient::Payment.new("pay_2", "pending"))
    fund

    expect(response).to have_http_status(:created)
    expect(escrow.reload.psp_payment_id).to eq("pay_2")
  end

  it "locks the escrow row before calling the PSP" do
    statements = []
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, payload| statements << payload[:sql] }

    fund

    ActiveSupport::Notifications.unsubscribe(subscriber)
    expect(statements).to include(a_string_matching(/FROM "escrows".*FOR UPDATE/m))
  end
end

RSpec.describe "GET /gigs/:gig_id/escrow", type: :request do
  let(:gig) { create_gig(company_id: "company-a", status: "awarded") }
  let!(:escrow) { Escrow.create!(gig: gig, amount_cents: 900, currency: "BRL") }

  it "shows the escrow to the owning company" do
    get "/gigs/#{gig.id}/escrow", headers: company_headers(company_id: "company-a")

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include("id" => escrow.id, "amount_cents" => 900, "status" => "pending")
  end

  it "answers 404 to another company and 403 to a candidate" do
    get "/gigs/#{gig.id}/escrow", headers: company_headers(company_id: "company-b")
    expect(response).to have_http_status(:not_found)

    get "/gigs/#{gig.id}/escrow", headers: candidate_headers
    expect(response).to have_http_status(:forbidden)
  end
end
