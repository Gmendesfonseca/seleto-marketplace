require "rails_helper"

RSpec.describe "POST /gigs/:gig_id/escrow/dispute", type: :request do
  let(:escrow) { create_escrow("funded") }
  let(:owner) { company_headers(company_id: "company-a") }
  let(:candidate) { candidate_headers(profile_id: "person-1") }

  def dispute(headers: owner, reason: "Not delivered", gig_id: escrow.gig_id)
    post "/gigs/#{gig_id}/escrow/dispute", params: { reason: reason }, headers: headers, as: :json
  end

  it "lets the company dispute a funded escrow and records the reason and opener" do
    dispute

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include(
      "status" => "disputed", "dispute_reason" => "Not delivered", "disputed_by" => "company", "payout_status" => nil
    )
    expect(response.parsed_body["disputed_at"]).to be_present
    expect(OutboxEvent.count).to eq(0)
  end

  it "lets the accepted candidate dispute it" do
    dispute(headers: candidate, reason: "Scope changed")

    expect(response).to have_http_status(:ok)
    expect(escrow.reload).to have_attributes(status: "disputed", disputed_by: "candidate", dispute_reason: "Scope changed")
  end

  it "answers 404 to another company or candidate and 401 without a token" do
    dispute(headers: company_headers(company_id: "company-b"))
    expect(response).to have_http_status(:not_found)

    dispute(headers: candidate_headers(profile_id: "person-2"))
    expect(response).to have_http_status(:not_found)

    dispute(headers: {})
    expect(response).to have_http_status(:unauthorized)
    expect(escrow.reload).to be_funded
  end

  it "answers 422 without a reason or with one that is too long" do
    [ "", "   ", nil, "x" * 1001 ].each do |reason|
      dispute(reason: reason)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["errors"]).to have_key("dispute_reason")
    end
    expect(escrow.reload).to be_funded
  end

  {
    "pending" => "escrow_not_funded", "disputed" => "already_disputed", "released" => "already_released",
    "refunding" => "refund_in_progress", "refunded" => "already_refunded"
  }.each do |status, error|
    it "answers 409 #{error} for a #{status} escrow" do
      other = create_escrow(status)

      dispute(gig_id: other.gig_id)

      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body).to eq("error" => error)
    end
  end

  it "answers 409 for a gig that has no escrow" do
    dispute(gig_id: create_gig(company_id: "company-a").id)

    expect(response.parsed_body).to eq("error" => "gig_not_awarded")
  end

  it "lets the company concede by releasing a disputed escrow, keeping the dispute on record" do
    dispute

    post "/gigs/#{escrow.gig_id}/escrow/release", headers: owner

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include("status" => "released", "dispute_reason" => "Not delivered")
    expect(OutboxEvent.pluck(:event_type)).to eq([ "escrow.released" ])
  end

  it "shows the dispute to the company and the accepted candidate, not to other candidates" do
    dispute

    [ owner, candidate ].each do |headers|
      get "/gigs/#{escrow.gig_id}/escrow", headers: headers
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include("dispute_reason" => "Not delivered", "disputed_by" => "company")
    end

    get "/gigs/#{escrow.gig_id}/escrow", headers: candidate_headers(profile_id: "person-2")
    expect(response).to have_http_status(:forbidden)
  end
end
