require "rails_helper"

RSpec.describe "POST /gigs/:gig_id/escrow/release", type: :request do
  let(:gig) { create_gig(company_id: "company-a", status: "awarded") }
  let!(:escrow) { Escrow.create!(gig: gig, amount_cents: 900, currency: "BRL", psp_payment_id: "pay_1") }
  let(:owner) { company_headers(company_id: "company-a") }

  before { create_bid(gig, profile_id: "person-1", status: "accepted") }

  def release(headers: owner, gig_id: gig.id)
    post "/gigs/#{gig_id}/escrow/release", headers: headers
  end

  it "releases a funded escrow and stamps released_at" do
    escrow.mark_funded!

    release

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include("id" => escrow.id, "status" => "released")
    expect(response.parsed_body["released_at"]).to be_present
    expect(escrow.reload).to be_released
    expect(escrow.released_at).to be_within(5.seconds).of(Time.current)
  end

  it "writes one escrow.released outbox event in the release transaction" do
    escrow.mark_funded!

    release

    outbox = OutboxEvent.where(event_type: "escrow.released").to_a
    expect(outbox.size).to eq(1)
    expect(outbox.first.payload).to include("eventId" => outbox.first.id, "type" => "escrow.released")
    expect(outbox.first.payload["data"]).to eq(
      "gigId" => gig.id.to_s, "escrowId" => escrow.id.to_s, "companyId" => "company-a",
      "profileId" => "person-1", "amountCents" => 900, "currency" => "BRL"
    )
  end

  it "writes no outbox event when the release is refused" do
    release
    escrow.mark_funded!
    release
    release
    release(headers: company_headers(company_id: "company-b"))

    expect(OutboxEvent.count).to eq(1)
  end

  it "answers 409 and leaves a pending escrow alone" do
    release

    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to eq("error" => "escrow_not_funded")
    expect(escrow.reload).to be_pending
  end

  it "answers 409 to a second release and keeps the first released_at" do
    escrow.mark_funded!
    release
    released_at = escrow.reload.released_at

    release

    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to eq("error" => "already_released")
    expect(escrow.reload.released_at).to eq(released_at)
  end

  it "answers 404 to another company and releases nothing" do
    escrow.mark_funded!

    release(headers: company_headers(company_id: "company-b"))

    expect(response).to have_http_status(:not_found)
    expect(escrow.reload).to be_funded
  end

  it "answers 403 to a candidate and 401 without a token" do
    escrow.mark_funded!

    release(headers: candidate_headers(profile_id: "person-1"))
    expect(response).to have_http_status(:forbidden)

    release(headers: {})
    expect(response).to have_http_status(:unauthorized)
    expect(escrow.reload).to be_funded
  end

  it "answers 409 for a gig that has no escrow" do
    open_gig = create_gig(company_id: "company-a")

    release(gig_id: open_gig.id)

    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to eq("error" => "gig_not_awarded")
  end
end
